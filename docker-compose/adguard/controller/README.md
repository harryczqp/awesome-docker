# AdGuard Home 与 OpenWrt 临时 DNS 转发

在 1800x 的本目录以普通用户运行 `./agh`。脚本在父目录调用 `sudo podman-compose -f docker-compose.yaml`，使用官方 AdGuard Home 镜像。用户级 systemd 运行续约控制器，复用当前用户的 SSH 配置。路由器只接收临时命令和内存中的 nftables 表 `ip agh_lease` 和可选的 `ip6 agh_lease`。

## 部署或重建

宿主机需要 sudo、Podman、podman-compose、systemd 用户会话、Python 3、PyYAML、支持 bcrypt 的 libcrypt、dig 和 SSH。1800x 已开启用户 linger 和 podman-restart.service。换机后用 `loginctl show-user "$USER" -p Linger` 和 `sudo systemctl is-enabled podman-restart.service` 检查开机启动条件。

```bash
# 首次部署，指定 1800x 的固定内网地址
./agh deploy --address 192.168.111.178

# 原机重建容器，沿用配置、账号、规则和客户端清单
./agh deploy
./agh status
```

首次部署使用官方镜像 v1.0.3，可在父目录的可选 `.env` 里用 `IMAGE_TAG` 指定版本。脚本先检查 Compose 和镜像，重建时撤销临时转发，再执行 `up -d --force-recreate`。已有配置和过滤订阅以持久化数据为准。新机首次启动后可在管理页查看各订阅下载状态和规则数。

管理页为 http://192.168.111.178:13001 ，首次初始化时用户名和密码均为 `admin`。重新部署沿用卷内账号。host 模式下，管理端口 13001 和 DNS 端口 1053 由 AdGuard Home 配置决定。

Compose 的 `data` 命名卷同时挂载到容器的 `conf` 和 `work` 目录。备份时保存 `adguard_data` 卷根目录下的 `AdGuardHome.yaml`、`data/` 以及用户目录的 `~/.local/share/agh-lease/clients.json`。迁移时同时恢复 SSH 别名、已核实的主机密钥和登录权限，确保本机有对应监听地址，再执行 `./agh deploy`。systemd 直接运行此目录的代码，移动仓库后重新执行部署。

初始过滤规则包括 AdGuard DNS filter、HaGeZi Multi NORMAL 和 TIF Full，每 8 小时检查更新。缓存 32 MiB，遵循上游 TTL，拦截结果缓存 60 秒。AdGuard 的上游和引导解析均使用阿里和腾讯的 IP 形式 DoH，关闭 ECS、私网 PTR 上游和明文备用。pie 降级时直接使用原有的 TCP 53 上游。

## 接入路由器

客户端指 OpenWrt 路由器。先为每台配置独立 SSH Host 别名，确认批处理 SSH 能访问正确主机、具有 nft 权限，且路由器可直接访问 1800x 的 DNS 监听地址。接入需要 nft、ip、timeout 和 shell，TCP 探测使用 Lua 与 nixio，UDP 探测使用支持自定义端口的 nslookup。

```bash
./agh add pie --target 10.8.8.3 --upstream 223.5.5.5 --protocol tcp
./agh add w1700k --target 192.168.111.178 --target6 fd66:df0b:90d2:0:20c:29ff:feb3:6c5f --wan-dns --upstream 114.114.114.114 --protocol both
./agh status
./agh disable pie
./agh enable pie
./agh remove pie
```

增加其他路由器时替换 SSH 别名和原有 IPv4 上游。多上游重复指定 `--upstream`，协议选 `tcp`、`udp` 或 `both`。`--target` 指定路由器能直达的宿主机地址，默认取首次部署的内网 IP。脚本从远端路由读取来源地址，调整 AdGuard 的监听和允许列表，必要时短暂重启容器。相同别名再次执行 add 会更新配置。若经过中间 NAT 导致来源变化，改用双方直接互通的隧道地址。pie 使用 EasyTier 的 10.8.8.110 到 10.8.8.3，服务端口为 1053。容器采用主机网络，启动时需要已配置的监听 IP 全部就绪，Podman 按 `restart: always` 重试。

W1700K 使用局域网直连。`--wan-dns` 每轮从 OpenWrt 的 `/tmp/resolv.conf.d/resolv.conf.auto` 读取公网 DNS，合并显式上游。仅转发 dnsmasq 访问这些地址的 53 端口，源地址转换为路由器 LAN 地址。额外的 `114.114.114.114` 来自 Apple 国内域名规则。SSR Plus 的代理域名继续由本机 `127.0.0.1:5335` 处理。若固件调整了 DNS 服务用户、上游文件或 Apple 规则，升级后需复核。

`--target6` 指定 1800x 的 IPv6 内网地址，需选用可持续使用的地址。迁机或更换 LAN 前缀时检查卷内 DNS 监听地址和客户端清单。双栈探测通过后同时续期两张表，租约过期后新查询恢复使用原始上游。

## 验证与回退

```bash
./agh status
journalctl --user -u agh-lease.service -n 20 --no-pager
ssh pie 'nft list table ip agh_lease'
ssh w1700k 'nft list table ip agh_lease'
ssh w1700k 'nft list table ip6 agh_lease'
dig @192.168.111.1 www.qq.com A +short
dig @192.168.111.1 collector.dcdn.baidu.com A +short
dig @192.168.111.1 wifiapi02.51y5.net A +tcp +short
dig @192.168.110.254 www.qq.com A +short
dig @192.168.110.254 pos.baidu.com A +short

# 模拟控制器失联，等待 20 秒后检查租约和普通解析，再恢复
./agh pause
sleep 21
./agh status
dig @192.168.110.254 www.sohu.com A +short
./agh resume
```

控制器每 5 秒检查本机标记、公开域名及路由器到 AdGuard 的真实 DNS 查询，连续两轮成功后续期。保留自定义规则 `health.agh.home.arpa → 192.0.2.123`。探测失败时尝试主动清空集合。1800x 断电或 SSH 中断时，路由器内核在最后续期后 20 秒移除集合元素。已有的 TCP 转发连接在过期后再次发包时会被复位，UDP 旧连接受 conntrack 超时影响。客户端缓存、上游复用连接及重试时间会影响实际切换。

`pause` 暂停全部续期，重启或部署后恢复。长期停用单台使用 `disable`。删除使用 `remove`，在线时还会移除本工具创建的表。路由器重启后，控制器在 SSH、路由与 DNS 探测恢复后重建临时表。固件升级改变上游或协议后，用新参数重新执行 add。

pie 当前匹配路由器本机发往 `223.5.5.5:53` 的 TCP 连接，覆盖 PassWall 的直连分支。W1700K 当前接管 dnsmasq 发往 WAN DNS 的 IPv4、IPv6 TCP 和 UDP 请求。ChinaDNS-NG 对部分域名还会查询代理上游，可能采用代理返回的地址。IPv6 上游和应用自带加密 DNS 也可绕过 pie 的规则。ACTIVE 表示租约有效，实际拦截以终端结果为准。
