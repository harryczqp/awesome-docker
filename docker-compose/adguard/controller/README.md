# AdGuard Home 与 OpenWrt 临时 DNS 转发

本目录提供集中式 AdGuard Home 和 OpenWrt 临时 DNS 租约控制器。仓库只包含通用代码和脱敏环境变量模板。部署时复制 env.example 为同目录 env，填入实际地址、上游和客户端参数。env 被 Git 忽略，不要提交实际配置。

## 配置

env 中的 AGH_ADDRESS、AGH_VOLUME、端口、管理员账号、DoH 上游和 AGH_CLIENTS 控制部署。客户端使用一个逗号分隔的列表，每个名称对应一组 AGH_CLIENT_NAME_* 变量。每个客户端至少设置 SOURCE、TARGET、UPSTREAMS 或 WAN_DNS=true、PROTOCOL 和 ENABLED。双栈客户端同时设置 TARGET6 与 SOURCE6。UPSTREAMS 是显式降级 DNS，WAN_DNS=true 时还会动态合并路由器当前的 WAN DNS。

最小客户端条目可以按下面的形式添加。NAME 只使用字母、数字、下划线、短横线或点，变量名中的短横线和点改成下划线并转为大写。

    AGH_CLIENTS=router_a,router_b
    AGH_CLIENT_ROUTER_A_HOSTNAME=router-a
    AGH_CLIENT_ROUTER_A_SOURCE=192.0.2.20
    AGH_CLIENT_ROUTER_A_TARGET=192.0.2.10
    AGH_CLIENT_ROUTER_A_UPSTREAMS=223.5.5.5
    AGH_CLIENT_ROUTER_A_PROTOCOL=both
    AGH_CLIENT_ROUTER_A_WAN_DNS=false
    AGH_CLIENT_ROUTER_A_ENABLED=true

WAN DNS 客户端把 WAN_DNS 设为 true，脚本会每轮从路由器的运行时 WAN DNS 清单读取上游，并把 UPSTREAMS 作为显式降级 DNS 合并进去。模板文件 .env.example 包含完整的双客户端字段和双栈字段，可以直接复制后替换文档保留值。

示例模板使用文档保留地址和域名，不能直接用于生产。AGH_ADMIN_PASSWORD 只存放在部署主机的 env 中。设置 AGH_CLIENTS 后，控制器以 env 的客户端列表为准。客户端增删或改动后重新运行 agh deploy，脚本会先撤销旧租约再更新配置。启用环境变量清单后，add、remove、enable 和 disable 命令会拒绝直接修改运行时清单。

## 部署或重建

宿主机需要 sudo、Podman、podman-compose、systemd 用户会话、Python 3、PyYAML、支持 bcrypt 的 libcrypt、dig 和 SSH。先准备本地配置：

    cp .env.example .env
    chmod 600 .env
    $EDITOR .env

然后运行：

    cd controller
    ./agh deploy
    ./agh status

首次部署使用官方 AdGuard Home 镜像，默认版本为 v1.0.3。Compose 保留 data 命名卷并使用 host 网络。脚本重建容器时会撤销临时转发，完成后由控制器重新续约。管理地址、DNS 端口和卷名都来自 env。

## 工作方式

控制器每 5 秒检查 AdGuard 本地 DNS、健康标记、公开域名和路由器到 AdGuard 的真实 DNS 查询。通过后刷新路由器内存中的 nftables 租约，租约 TTL 为 20 秒。AdGuard 或控制器失联时租约自动过期，路由器恢复原有 DNS。路由器重启后，控制器在 SSH、路由和 DNS 探测恢复后重建临时表。

客户端只接收临时命令和内存中的 agh_lease 表。控制器通过 SSH 校验远端主机名和路由来源，防止主机身份或路径改变后继续转发。WAN DNS 模式会动态读取 OpenWrt 的 WAN DNS 文件，仅匹配 dnsmasq 发出的 DNS 请求，并保持原有上游作为降级路径。

## 验证与回退

    ./controller/agh status
    journalctl --user -u agh-lease.service -n 20 --no-pager
    ./controller/agh pause
    sleep 21
    ./controller/agh status
    ./controller/agh resume

pause 停止续约，等待 TTL 到期后恢复原有 DNS。resume 重新启动控制器。deploy 会保留持久化卷、过滤订阅、缓存和账号。仓库不包含 AdGuard 数据卷、查询日志、SSH 配置或客户端运行时 JSON。
