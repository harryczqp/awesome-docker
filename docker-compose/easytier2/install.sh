#!/bin/bash

# 确保脚本在遇到错误时立即退出
set -e

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
env_file="/etc/configs/easytier/.env2"

echo "--- Easytier Docker 部署脚本 ---"

# 根据本机运行时及可用 provider 选择；多个选项时由操作者决定。
declare -a providers=()
if command -v docker >/dev/null 2>&1; then
    if docker compose version >/dev/null 2>&1; then providers+=("docker compose"); fi
    if command -v docker-compose >/dev/null 2>&1 && docker-compose version >/dev/null 2>&1; then providers+=("docker-compose"); fi
fi
if command -v podman >/dev/null 2>&1; then
    if podman compose version >/dev/null 2>&1; then providers+=("podman compose"); fi
    if command -v podman-compose >/dev/null 2>&1 && podman-compose version >/dev/null 2>&1; then providers+=("podman-compose"); fi
fi
if [ ${#providers[@]} -eq 0 ]; then
    echo "错误: 未找到可用的容器运行时和 Compose provider。"
    exit 1
fi
if [ ${#providers[@]} -eq 1 ]; then
    choice=1
else
    echo "请选择与现有部署运行时匹配的 Compose provider："
    for i in "${!providers[@]}"; do echo "$((i + 1))) ${providers[$i]}"; done
    read -r -p "请输入编号: " choice
    if [[ ! "$choice" =~ ^[1-9][0-9]*$ ]] || (( choice > ${#providers[@]} )); then
        echo "错误: 无效的选择。"
        exit 1
    fi
fi
compose_name=${providers[$((choice - 1))]}
read -r -a compose <<< "$compose_name"
echo "使用 $compose_name。"

# Compose 读取宿主机配置；保留已经存在的配置，不覆盖旧的本地文件。
if [ ! -f "$env_file" ] && [ -f .env ]; then
    mkdir -p -- "$(dirname -- "$env_file")"
    cp -n -- .env "$env_file"
fi
if [ -f "$env_file" ]; then
    echo "使用已有环境文件 $env_file。"
    "${compose[@]}" up -d
    echo "Easytier 服务已在后台启动！"
    echo "你可以使用 '$compose_name logs -f easytier2' 查看日志。"
    exit 0
fi

echo "环境文件不存在，将进入交互式配置模式。"

# 引导用户输入必填项
read -r -p "请输入 Easytier 网络名称: " ET_NETWORK_NAME
read -r -s -p "请输入 Easytier 网络密钥: " ET_NETWORK_SECRET
echo

# 引导用户输入可选配置项，并提供默认值
read -r -p "请输入 Easytier IPv4 地址 (默认为 10.144.144.1): " ET_IPV4
if [ -z "$ET_IPV4" ]; then
    ET_IPV4="10.144.144.1"
fi

read -r -p "请输入 Easytier 网络端口: (例如: 11010)" ET_LISTENERS
read -r -p "请输入 Easytier 对等节点 (例如: udp://127.0.0.1:11010 留空则无): " ET_PEERS
read -r -p "请输入 Easytier 主机名 (留空则无): " ET_HOSTNAME
read -r -p "是否接受 DNS (true/false, 默认为 true): " ET_ACCEPT_DNS
if [ -z "$ET_ACCEPT_DNS" ]; then
    ET_ACCEPT_DNS="true"
fi

read -r -p "是否启用 QUIC 代理 (true/false, 默认为 true): " ET_ENABLE_QUIC_PROXY
if [ -z "$ET_ENABLE_QUIC_PROXY" ]; then
    ET_ENABLE_QUIC_PROXY="true"
fi

read -r -p "是否启用私有模式 (true/false, 默认为 true): " ET_PRIVATE_MODE
if [ -z "$ET_PRIVATE_MODE" ]; then
    ET_PRIVATE_MODE="true"
fi

read -r -p "请输入外部发现节点地址 (留空则无): " ET_EXTERNAL_NODE
read -r -p "请输入代理网络 (例如: 10.0.0.0/24->192.168.0.0/24, 留空则无): " ET_PROXY_NETWORKS

echo ""
echo "--- 配置信息预览 ---"
echo "网络名称: $ET_NETWORK_NAME"
echo "IPv4 地址: $ET_IPV4"
echo "网络端口: $ET_LISTENERS"
echo "对等节点: $ET_PEERS"
echo "主机名: $ET_HOSTNAME"
echo "接受 DNS: $ET_ACCEPT_DNS"
echo "启用 QUIC 代理: $ET_ENABLE_QUIC_PROXY"
echo "私有模式: $ET_PRIVATE_MODE"
echo "外部发现节点: $ET_EXTERNAL_NODE"
echo "代理网络: $ET_PROXY_NETWORKS"
echo ""

# 为独立 Docker Compose 的 dotenv 转义，并且绝不覆盖现有环境文件。
mkdir -p -- "$(dirname -- "$env_file")"
if ! (set -o noclobber; : > "$env_file") 2>/dev/null; then
    echo "无法创建环境文件；请检查 $env_file 是否已存在或目录是否可写。" >&2
    exit 1
fi
write_env() {
    local key="$1" value="$2"
    [ -n "$value" ] || return 0
    value=${value//\\/\\\\}
    value=${value//\"/\\\"}
    value=${value//\$/\$\$}
    value=${value//$'\t'/\\t}
    value=${value//$'\r'/\\r}
    printf '%s="%s"\n' "$key" "$value" >> "$env_file"
}
write_env ET_NETWORK_NAME "$ET_NETWORK_NAME"
write_env ET_NETWORK_SECRET "$ET_NETWORK_SECRET"
write_env ET_IPV4 "$ET_IPV4"
write_env ET_LISTENERS "$ET_LISTENERS"
write_env ET_PEERS "$ET_PEERS"
write_env ET_HOSTNAME "$ET_HOSTNAME"
write_env ET_ACCEPT_DNS "$ET_ACCEPT_DNS"
write_env ET_ENABLE_QUIC_PROXY "$ET_ENABLE_QUIC_PROXY"
write_env ET_PRIVATE_MODE "$ET_PRIVATE_MODE"
write_env ET_EXTERNAL_NODE "$ET_EXTERNAL_NODE"
write_env ET_PROXY_NETWORKS "$ET_PROXY_NETWORKS"
echo "成功创建环境文件 $env_file。"

# 使用 -f 参数指定你的 docker-compose 文件名
echo "启动 $compose_name..."
"${compose[@]}" up -d

echo ""
echo "Easytier 服务已在后台启动！"
echo "你可以使用 '$compose_name logs -f easytier2' 查看日志。"