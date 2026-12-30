"""Probe from both ends before renewing a short-lived OpenWrt nftables set."""
import hashlib
import ipaddress
import os
from pathlib import Path
import re
import shlex
import subprocess
import threading
import time

INTERVAL = 5
TTL = 20
MARKER = 'health.agh.home.arpa'
EXPECTED = '192.0.2.123'
TABLE = 'agh_lease'
DNS_PORT = int(os.environ.get('AGH_DNS_PORT', '1053'))


def remote(name, script):
    if not re.fullmatch('[a-zA-Z0-9][a-zA-Z0-9_.-]{0,62}', name):
        raise ValueError('无效 SSH 别名')
    directory = Path(os.environ['XDG_RUNTIME_DIR']) / 'agh-ssh'
    directory.mkdir(mode=0o700, exist_ok=True)
    command = ['ssh', '-T', '-oBatchMode=yes', '-oConnectTimeout=3',
               '-oStrictHostKeyChecking=yes', '-oUpdateHostKeys=no',
               '-oControlMaster=auto', '-oControlPersist=30',
               f'-oControlPath={directory}/%C', name, 'sh -es']
    result = subprocess.run(command, input=script + '\n', text=True, capture_output=True, timeout=8)
    if result.returncode:
        raise RuntimeError(result.stderr.strip()[-450:] or '远程检查未通过')
    return result.stdout.strip()


def check(address):
    def lookup(domain):
        result = subprocess.run(['dig', '+short', '+tries=1', '+time=2', '-p', str(DNS_PORT),
                                 '@' + address, domain, 'A'], capture_output=True, text=True, timeout=4)
        return result.stdout.splitlines() if result.returncode == 0 else []
    if EXPECTED not in lookup(MARKER):
        return False
    for domain in ('www.qq.com', 'www.baidu.com'):
        for value in lookup(domain):
            try:
                if ipaddress.IPv4Address(value).is_global:
                    return True
            except ValueError:  # CNAME
                continue
    return False


# OpenWrt's nslookup only sends UDP. Use its existing Lua/nixio for DNS over TCP.
TCP_PROBE = """
if ! timeout 3 lua - HOST PORT <<'LUA'
local nixio = require('nixio')
local family = arg[1]:find(':') and 'inet6' or 'inet'
local s = assert(nixio.socket(family, 'stream'))
assert(s:connect(arg[1], tonumber(arg[2])))
local function read_exact(length)
    local output = ''
    while #output < length do
        local data = assert(s:recv(length - #output))
        assert(#data > 0)
        output = output .. data
    end
    return output
end
local query = nixio.bin.unhexlify('1ac001000001000000000000066865616c74680361676804686f6d6504617270610000010001')
local frame = string.char(0, #query) .. query
assert(s:send(frame) == #frame)
local high, low = read_exact(2):byte(1, 2)
local reply = read_exact(high * 256 + low)
assert(reply:sub(1, 2) == query:sub(1, 2) and reply:byte(3) >= 128)
assert(reply:byte(4) % 16 == 0 and reply:byte(8) == 1)
assert(reply:sub(-4) == string.char(192, 0, 2, 123))
LUA
then echo 'TCP DNS marker failed' >&2; exit 1; fi
"""


def endpoint(address):
    return f'[{address}]:{DNS_PORT}' if ':' in address else f'{address}:{DNS_PORT}'


def probe(address, protocol):
    commands = []
    if protocol in ('tcp', 'both'):
        commands.append(TCP_PROBE.replace('HOST', address).replace('PORT', str(DNS_PORT)))
    if protocol in ('udp', 'both'):
        commands.append(f"timeout 3 nslookup -type=A {MARKER} '{endpoint(address)}' | grep -Fq '{EXPECTED}' || exit 1")
    return '\n'.join(commands) + '\n'


def routes(client):
    yield 'ip', str(ipaddress.IPv4Address(client['target'])), str(ipaddress.IPv4Address(client['source']))
    if client.get('target6'):
        yield 'ip6', str(ipaddress.IPv6Address(client['target6'])), str(ipaddress.IPv6Address(client['source6']))


def upstreams(name, client):
    servers = set(client['upstream'])
    if client.get('wan_dns'):
        resolvers = remote(name, 'cat /tmp/resolv.conf.d/resolv.conf.auto')
        for line in resolvers.splitlines():
            fields = line.split()
            if len(fields) >= 2 and fields[0] == 'nameserver':
                ip = ipaddress.ip_address(fields[1])
                if ip.is_global and not ip.is_multicast:
                    servers.add(str(ip))
    return [ipaddress.ip_address(server) for server in sorted(servers)]


def rules(family, target, source, client, servers):
    version = 6 if family == 'ip6' else 4
    addresses = ', '.join(str(ip) for ip in servers if ip.version == version)
    if not addresses:
        raise ValueError(f'缺少 IPv{version} 上游')
    protocol = client['protocol']
    match = {'tcp': 'tcp', 'udp': 'udp', 'both': 'meta l4proto { tcp, udp } th'}[protocol]
    # dnsmasq selects a WAN source before local DNAT. Return replies via the LAN.
    owner = ''
    snat = ''
    if client.get('wan_dns'):
        owner = 'meta skuid "dnsmasq" '
        snat = f'''
    chain source_dns {{
        type nat hook postrouting priority srcnat - 5; policy accept;
        {family} daddr {target} {match} dport 1053 ct original proto-dst 53 ct original {family} daddr @active counter snat to {source}
    }}'''
    # NAT decisions survive set expiry. Only reject stale redirected flows.
    guard = ''
    if protocol != 'udp':
        guard = f'''
    chain expire_tcp {{
        type filter hook output priority 5; policy accept;
        {family} daddr {target} tcp dport 1053 ct original proto-dst 53 ct original {family} daddr @active return
        {family} daddr {target} tcp dport 1053 ct original proto-dst 53 ct original {family} daddr {{ {addresses} }} counter reject with tcp reset
    }}'''
    if client.get('wan_dns') and protocol != 'tcp':
        icmp = 'icmpv6' if version == 6 else 'icmp'
        guard += f'''
    chain expire_udp {{
        type filter hook output priority 5; policy accept;
        {family} daddr {target} udp dport 1053 ct original proto-dst 53 ct original {family} daddr != @active counter reject with {icmp} type port-unreachable
    }}'''
    body = f'''
    set active {{ type ipv{version}_addr; flags timeout; timeout {TTL}s; }}
    chain direct_dns {{
        type nat hook output priority dstnat - 5; policy accept;
        {owner}{family} daddr @active {match} dport 53 counter dnat to {endpoint(target)}
    }}{snat}{guard}'''
    stamp = 'agh-lease-v1-' + hashlib.sha256(body.encode()).hexdigest()[:12]
    table = f'{family} {TABLE}'
    create = f'''table {table} {{
    comment "{stamp}"
{body}
}}'''
    refresh = f'''flush set {table} active
add element {table} active {{ {addresses} }}'''
    return stamp, create, refresh


def inspect_table(family):
    return f'''current=$(nft list table {family} {TABLE} 2>/dev/null || true)
if [ -n "$current" ]; then
    echo "$current" | grep -q 'comment "agh-lease-v1-' || {{ echo 'unmanaged table' >&2; exit 1; }}
fi
'''


def revoke(name, remove=False):
    script = ''
    for family in ('ip', 'ip6'):
        table = f'{family} {TABLE}'
        action = f'delete table {table}' if remove else f'flush set {table} active'
        script += inspect_table(family) + f'if [ -n "$current" ]; then nft {action}; fi\n'
    remote(name, script)


def renew(name, client, activate):
    hostname = shlex.quote(client['hostname'])
    script = f'''[ "$(cat /proc/sys/kernel/hostname)" = {hostname} ] || {{ echo 'identity changed' >&2; exit 1; }}
'''
    servers = upstreams(name, client)
    updates = []
    for family, address, source in routes(client):
        version = 6 if family == 'ip6' else 4
        script += f'''route=$(ip -{version} route get {address})
echo "$route " | grep -Fq ' src {source} ' || {{ echo 'route changed' >&2; exit 1; }}
'''
        script += probe(address, client['protocol'])
        stamp, create, refresh = rules(family, address, source, client, servers)
        updates.append(inspect_table(family) + f'''
if ! echo "$current" | grep -Fq '{stamp}'; then
    if [ -n "$current" ]; then echo 'delete table {family} {TABLE}'; fi
    cat <<'NFT'
{create}
NFT
fi
cat <<'NFT'
{refresh}
NFT
''')
    # Probe both families before activation and update them in one transaction.
    mode = '' if activate else '-c '
    script += 'batch=$(\n' + ''.join(updates) + ') || exit 1\n'
    script += f'echo "$batch" | nft {mode}-f -\n'
    remote(name, script)


def worker(name, address, client):
    previous = None
    healthy = False
    leased = True  # A previous controller may have left an unexpired lease.
    while True:
        start = time.monotonic()
        try:
            if not check(address):
                raise RuntimeError('AdGuard local DNS unhealthy')
            renew(name, client, healthy)
            state = 'ACTIVE' if healthy else 'RECOVERING'
            leased = leased or healthy
            healthy = True
        except (OSError, RuntimeError, ValueError, subprocess.SubprocessError) as error:
            healthy = False
            state = f'NOT RENEWING: {error}'
            if leased:
                leased = False
                try:
                    revoke(name)
                except (OSError, RuntimeError, subprocess.SubprocessError) as withdrawal:
                    state += f' (waiting for expiry: {withdrawal})'
        if previous != state:
            print(time.strftime('%F %T'), name, state, flush=True)
            previous = state
        time.sleep(max(0.1, INTERVAL - (time.monotonic() - start)))


def control(cfg):
    enabled = {name: c for name, c in cfg['clients'].items() if c['enabled']}
    if not enabled:
        print('No enabled routers', flush=True)
    workers = [threading.Thread(target=worker, args=(name, cfg['address'], client), daemon=True)
               for name, client in enabled.items()]
    for thread in workers:
        thread.start()
    while all(thread.is_alive() for thread in workers):
        time.sleep(INTERVAL)
    raise RuntimeError('控制线程异常退出，等待 systemd 重启')


def status(cfg):
    print('AdGuard', cfg['address'], 'OK' if check(cfg['address']) else 'UNHEALTHY')
    service = subprocess.run(['systemctl', '--user', 'is-active', 'agh-lease.service'],
                             capture_output=True, text=True)
    print('Controller', service.stdout.strip() or 'UNKNOWN')
    for name, client in cfg['clients'].items():
        print(name, client['protocol'], 'enabled' if client['enabled'] else 'disabled')
        try:
            for family, target, _ in routes(client):
                current = remote(name, inspect_table(family) + 'echo "$current"')
                expiry = re.search(r'expires ([0-9a-z.]+)', current)
                state = f'ACTIVE  剩余 {expiry[1]}' if expiry else 'INACTIVE  原有上游'
                print(' ', endpoint(target), state)
        except (OSError, RuntimeError, subprocess.SubprocessError) as error:
            print(name, 'UNKNOWN', error)
