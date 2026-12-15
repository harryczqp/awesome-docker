# Compose 应用部署规范

本规范适用于本仓库 `docker-compose/` 下新增和调整的应用。优先遵循应用上游要求和现有服务的实际运行方式；确需例外时，在应用目录的 README 中说明原因。不要为了统一格式而改变已有服务的运行行为。

## 目录与职责

- 每个应用或一组紧密关联的服务放在 `docker-compose/<应用名>/`，目录名使用小写和连字符；新文件优先命名为 `docker-compose.yaml`。
- Compose 文件描述镜像、网络、挂载、非敏感参数和服务关系。属于同一应用、需要一起管理的组件放在同一份 Compose 文件中。
- 需要持久保存的真实环境变量放在宿主机 `/etc/configs/<应用名>/.env`；其他需要手动维护的应用配置优先放在 `/etc/configs/<应用名>/`。
- 可在应用目录提供无密钥的 `.env.sample` 和 README，记录所需变量、配置位置、启动方式与依赖。已有无密钥的 `.env.example` 继续保留；迁移用的本地 `.env.example` 原值备份必须被 Git 忽略，绝不可提交。实际 `.env` 不提交 Git。
- 数据库数据、应用生成的数据和缓存优先使用命名卷；如果上游要求绑定目录或有明确运维需要，可使用宿主机目录并说明。

## 环境变量与密钥

在 Compose 中用绝对路径引用实际环境文件：

```yaml
services:
  app:
    env_file:
      - /etc/configs/app/.env
```

- 密码、令牌、API 密钥等放在受保护的配置文件中，不写入 Compose、示例、README 或日志。合理设置文件及目录权限；例如 root 运行的服务可以使用 `root:root`、文件 `600`。实际权限需满足运行 Compose 的用户及容器的读取需求。
- 无敏感信息的端口、时区和功能开关可直接写在 Compose 的 `environment` 或其他对应字段中；需要集中维护时也可放在 `.env`。同名变量在 `environment` 中的设置会覆盖 `env_file` 中的设置，应避免无意覆盖。
- `env_file` 用于设置容器环境，不等于为 Compose 文件中的 `${VAR}` 插值提供变量。若确实需要插值，按目标 provider 明确指定受支持的 `--env-file /etc/configs/<应用名>/.env` 和完整的 `config`、`up`、`down` 命令，并检查 shell 环境变量覆盖 env-file 的优先级；不要把 dotenv 文件当 shell 脚本执行。容器内的 shell 变量在 Compose 文件中须写成 `$$VAR`。避免输出包含密钥的完整解析配置；非敏感值也可直接写在 Compose 中。
- 检查 Git 忽略规则是否覆盖真实环境文件；迁移现有配置前核对引用、权限和内容一致性，避免泄露或覆盖已有配置。

## 已迁移应用的配置

把实施工作树中对应应用目录的本地 `.env.example` 原值备份复制到表中的宿主机路径；不要在仓库提交或输出备份内容。备份不存在时按变量名从既有服务配置恢复，不要用示例值覆盖实际凭据。只在目标宿主机选用该应用原有的运行时和 provider，勿把配置解析输出保存到日志。应用初始化参数对已有数据的作用还应按镜像上游说明确认。

| Compose 应用目录 | 容器读取的环境文件 | 保留的原有字段 |
|---|---|---|
| `base/rabbitmq` | `/etc/configs/rabbitmq/.env` | `RABBITMQ_DEFAULT_USER`, `RABBITMQ_DEFAULT_PASS` |
| `cliproxyapi` | `/etc/configs/cli-proxy-api/.env` | `CPA_MANAGEMENT_KEY`, `LOGIN_PASSWORD` |
| `code-server` | `/etc/configs/code-server/.env` | `PASSWORD` |
| `firecrawl` | `/etc/configs/firecrawl/.env` | `POSTGRES_USER`, `POSTGRES_PASSWORD`, `NUQ_RABBITMQ_URL`, `BULL_AUTH_KEY` |
| `gemini-web2api-go` | `/etc/configs/gemini-web2api-go/.env` | `ADMIN_TOKEN` |
| `moontv` | `/etc/configs/moontv/.env` | `USERNAME`, `PASSWORD` |
| `moontvplus` | `/etc/configs/moontvplus/.env` | `USERNAME`, `PASSWORD` |
| `pansou-pancheck` | `/etc/configs/pansou-pancheck/.env` | `AUTH_USERS`, `AUTH_JWT_SECRET`, `PANSOU_AUTH_USERNAME`, `PANSOU_AUTH_PASSWORD`, `DATABASE_USER`, `DATABASE_PASSWORD`, `REDIS_PASSWORD`, `ADMIN_PASSWORD` |
| `next-chat` | `/etc/configs/next-chat/.env` | `CODE`, `OPENAI_API_KEY` |
| `wg-easy` | `/etc/configs/wg-easy/.env` | `PASSWORD_HASH` |

Firecrawl 的 `.env.sample` 是无密钥的变量示例；实际连接队列时由 `NUQ_RABBITMQ_URL` 提供完整连接地址，不由示例的 `RABBITMQ_USER` 和 `RABBITMQ_PASSWORD` 自动组合。其 PostgreSQL 用户及密码由环境文件提供；数据库及地址由 Compose 提供。CLI Proxy API 的管理密钥还需与其外部 `config.yaml` 一致。wg-easy 的哈希在 dotenv 单引号中按实际值存储，无需复制 Compose 原先用于转义的双美元符号。


MySQL、PostgreSQL 和 cloudflared 的启动、配置检查和停止命令须按宿主机实际 provider 加上对应的 `--env-file /etc/configs/<应用>/.env`，例如 `podman compose --env-file /etc/configs/mysql/.env up -d`；同名 shell 变量优先（包括显式空值），未设置时使用该文件。缺少字段时 Compose 按原有插值行为提供空值；不要输出完整解析结果。

以下示例分别在相应应用目录运行；`config` 输出重定向以免泄露配置。以下 shell 前缀屏蔽与文件重名的变量；`TZ` 是可选时区，Compose 默认 `Asia/Shanghai`。

```sh
# base/mysql
env -u MYSQL_ROOT_PASSWORD docker compose --env-file /etc/configs/mysql/.env config >/dev/null
env -u MYSQL_ROOT_PASSWORD docker compose --env-file /etc/configs/mysql/.env up -d
env -u MYSQL_ROOT_PASSWORD docker compose --env-file /etc/configs/mysql/.env down
# base/postgres
env -u POSTGRES_USER -u POSTGRES_PASSWORD -u POSTGRES_DB docker compose --env-file /etc/configs/postgres/.env config >/dev/null
env -u POSTGRES_USER -u POSTGRES_PASSWORD -u POSTGRES_DB docker compose --env-file /etc/configs/postgres/.env up -d
env -u POSTGRES_USER -u POSTGRES_PASSWORD -u POSTGRES_DB docker compose --env-file /etc/configs/postgres/.env down
# cloudflared
env -u TUNNEL_TOKEN docker compose --env-file /etc/configs/cloudflared/.env config >/dev/null
env -u TUNNEL_TOKEN docker compose --env-file /etc/configs/cloudflared/.env up -d
env -u TUNNEL_TOKEN docker compose --env-file /etc/configs/cloudflared/.env down
```

MySQL、PostgreSQL、Redis 和 cloudflared 继续分别从 `/etc/configs/mysql/.env`、`/etc/configs/postgres/.env`、`/etc/configs/redis/.env` 和 `/etc/configs/cloudflared/.env` 读取容器变量。MySQL 健康检查在容器内读取 `MYSQL_ROOT_PASSWORD`。Redis 原有命令参数和 `REDISCLI_AUTH` 使用 Compose 插值，启动和停止时必须显式加载同一环境文件，并屏蔽 shell 中同名变量的优先覆盖，例如在 `base/redis` 目录使用：

```sh
env -u REDIS_PASSWORD docker compose --env-file /etc/configs/redis/.env config >/dev/null
env -u REDIS_PASSWORD docker compose --env-file /etc/configs/redis/.env up -d
```

停止时使用相同的前缀和 `down`。如果目标宿主机使用独立 `docker-compose`、`podman compose` 或独立 `podman-compose`，替换命令并先确认实际 provider 支持 `--env-file`；始终保留 `env -u REDIS_PASSWORD` 和同一配置路径。不要把环境文件当 shell 脚本执行。

`easytier/install.sh` 保留原有入口。`easytier2` 和 `easytier3` 使用各自目录的 `env.template`，分别初始化 `/etc/configs/easytier/.env2` 和 `/etc/configs/easytier/.env3`；已有文件不要覆盖，保留各实例的网络和地址配置。先创建目录并以权限 600 安装模板，填好配置后在对应应用目录执行所选 provider 的命令（以下为 Docker Compose 示例；Podman 宿主机使用其实际 provider）：

```sh
# 在 easytier2 目录；如目标已存在，跳过 install 并核对现有值
sudo mkdir -p /etc/configs/easytier
sudo install -m 600 env.template /etc/configs/easytier/.env2
# 编辑 /etc/configs/easytier/.env2 后：
docker compose config >/dev/null
docker compose up -d
# 停止：docker compose down
```

在 `easytier3` 目录使用相同命令，将目标改为 `/etc/configs/easytier/.env3`。这些文件通过 Compose 的 `env_file` 注入容器，不需要用于插值的 `--env-file`。不要在同一网络中重复使用实例 IPv4；启动前确认对应网络、端口和持久卷。

## 网络与基础服务

- 优先复用现有的 PostgreSQL、Redis、RabbitMQ 等 base 服务，按实际需要申请数据库、账号或连接配置，不为每个应用重复部署一套基础设施。
- 网络模式按服务需求选择。base 服务通常使用 host 网络；应用可按需使用 bridge、端口映射或 host 网络。只开放需要的端口，并确认是否需要绑定到本机地址。
- 容器访问宿主机服务时，根据目标宿主机的 Docker 或 Podman 网络和应用配置确认访问地址；外部已有服务的可用性需要单独检查，Compose 内的 `depends_on` 不管理外部服务。

## 运行与验证

- 根据目标宿主机实际安装的运行时和 Compose provider 选择命令：Docker 使用 `docker compose`，仅安装独立版本的宿主机使用现有的 `docker-compose`；Podman 使用 `podman compose`（先确认它实际调用的 provider）或已安装的独立 `podman-compose`。沿用该应用既有入口和运行时，不跨运行时替换容器。检查镜像来源、版本、端口、容器名称和持久化路径；根据服务实际需要设置重启策略、健康检查和日志限制。不要假设不同运行时下 `always` 与 `unless-stopped` 的开机行为完全相同，应结合实际启动机制验证。
- 创建前阅读上游文档和本仓库相邻服务的配置；涉及共享基础设施时核实连接方式、权限和依赖启动顺序。
- 部署前用目标机器实际使用的同一 provider 验证，例如 `docker compose config >/dev/null`、`docker-compose config >/dev/null`、`podman compose config >/dev/null` 或 `podman-compose config >/dev/null`，再用同一命令执行 `up -d`。解析结果及错误信息可能包含密钥，禁止写入日志或聊天；离线测试只使用隔离的模拟值。
- 需要实际部署时，检查容器状态、日志和适当的健康接口，并验证关键依赖及持久化位置。只有完成对应检查后才能声称服务可用。
- 已有运行中服务的配置修改、重建或重启，先确认操作范围并获得用户授权；变更前保留可恢复的原配置。避免无关服务受到影响。

## 新应用检查清单

1. 确认上游部署要求、现有基础服务、端口及持久化位置。
2. 在应用目录编写 Compose，并在 `/etc/configs/<应用名>/` 准备受保护的真实配置；需要时提供无密钥的示例和 README。
3. 区分 Compose 插值与容器 `env_file`，检查变量优先级和 Git 忽略规则。
4. 按部署范围解析配置并完成运行验证；记录配置路径、依赖和必要的启动方式。
