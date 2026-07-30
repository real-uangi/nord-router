# nord-router

基于官方 NordVPN Linux CLI、NordLynx 和 Dante 的容器化 SOCKS5 路由器。
容器启动后会：

- 启动并监督 `nordvpnd`
- 使用 token 完成无界面登录
- 固定使用 NordLynx，并启用 Kill Switch 和自动连接
- 等待 `nordlynx` 接口真正就绪后启动 Dante
- 在 `1080/TCP` 提供无鉴权 SOCKS5 代理
- 根据 `LOCAL_NETS` 配置 NordVPN allowlist，避免指定内网段进入 VPN

## 安全警告

Dante 刻意与 `openvpn-dante-router` 保持一致，监听 `0.0.0.0:1080`
且不启用身份认证。不要把该端口无条件暴露到公网。

建议至少采取一种限制：

- 通过宿主机防火墙只允许可信来源 IP
- 仅发布到回环地址：`-p 127.0.0.1:1080:1080`
- 仅在可信私网或其他受控隧道内访问

NordVPN 的 allowlist 会让 `1080/TCP` 的入口和响应流量绕过 VPN，
而 Dante 新建的外连仍经 `nordlynx` 发出。Kill Switch 用于在 VPN
断开时阻止代理回落到宿主机原始公网出口。

## 运行要求

- Linux Docker 20+，推荐启用 Buildx
- 宿主机内核支持 WireGuard/NordLynx
- 容器具有 `NET_ADMIN` 能力
- 按 NordVPN 官方容器说明设置
  `net.ipv6.conf.all.disable_ipv6=0`
- 有效的 NordVPN access token

本镜像仅支持 NordLynx，不需要挂载 `/dev/net/tun`。

## 环境变量

### 登录凭据

只有未登录时才要求提供 token，读取优先级如下：

1. `NORDVPN_TOKEN_FILE` 指定的文件
2. `/run/secrets/nordvpn_token`
3. `NORDVPN_TOKEN` 环境变量

推荐使用只读 secret 文件。启动脚本不会打印 token，也不会启用 shell
trace。

### 连接目标

`NORDVPN_CONNECT` 可选，未设置时连接官方推荐的最快服务器。它接受
NordVPN CLI 支持的零到两个位置参数，例如：

```text
Japan
jp35
United_States New_York
```

该变量只接受位置参数，不接受以 `-` 开头的 CLI 选项。

### NordVPN 自定义 DNS

`NORDVPN_DNS` 控制 NordVPN 隧道使用的自定义 DNS，默认值为：

```text
1.1.1.1 8.8.8.8
```

它接受一或两个空格分隔的 IPv4 地址，并在启用 Kill Switch 前应用。例如，
可仅使用 Cloudflare DNS：

```bash
-e NORDVPN_DNS='1.1.1.1'
```

如需禁用 NordVPN 自定义 DNS，显式传入空值：

```bash
-e NORDVPN_DNS=''
```

Docker 的 `--dns` 仅用于 NordVPN 隧道建立前的容器启动解析；它不替代
`NORDVPN_DNS` 的 VPN 内 DNS 策略。

### 内网旁路

`LOCAL_NETS` 是逗号分隔的 IPv4 CIDR。默认值为：

```text
10.0.0.0/8,172.16.0.0/12,192.168.0.0/16
```

未设置、空字符串或仅包含空白时都会回退到该默认值。容器每次启动都会
清空并重建 NordVPN allowlist，因此不要依赖容器内手工添加的规则。

### 代理日志

`DANTE_LOG_MODE` 控制 Dante 的连接日志，默认值为 `errors`：仅记录错误，
避免高并发短连接时 Docker 日志 I/O 成为转发瓶颈。排障时可设置为
`connections`，恢复连接、断开和错误日志：

```bash
-e DANTE_LOG_MODE=connections
```

其他值会使 Dante 在启动前失败，不会以未知日志策略启动代理。

## 本地构建

```bash
docker build -t nord-router:local .
```

镜像基于 `debian:bookworm-slim`。NordVPN 在构建时从其 Debian stable
仓库安装最新版本；s6-overlay 版本固定，但可显式覆盖：

```bash
docker build \
  --build-arg S6_OVERLAY_VERSION=3.2.1.0 \
  -t nord-router:local .
```

## 运行

### 使用 secret 文件（推荐）

先根据 `token.example.txt` 创建一个不提交到仓库的
`nordvpn-token.txt`，然后运行：

```bash
docker run -d --name nord-router \
  --hostname nord-router \
  --cap-add=NET_ADMIN \
  --sysctl net.ipv6.conf.all.disable_ipv6=0 \
  -p 127.0.0.1:1080:1080 \
  -e NORDVPN_TOKEN_FILE=/run/secrets/nordvpn_token \
  -e NORDVPN_CONNECT=Japan \
  -e NORDVPN_DNS='1.1.1.1 8.8.8.8' \
  -e LOCAL_NETS='10.0.0.0/8,172.16.0.0/12,192.168.0.0/16' \
  -v "$PWD/nordvpn-token.txt:/run/secrets/nordvpn_token:ro" \
  ghcr.io/real-uangi/nord-router:latest
```

如需从其他机器访问，将端口发布改为 `-p 1080:1080`，并先配置宿主机
防火墙，只允许可信来源。

### 使用环境变量

环境变量会出现在 Docker 容器元数据中，只建议用于临时测试：

```bash
docker run -d --name nord-router \
  --hostname nord-router \
  --cap-add=NET_ADMIN \
  --sysctl net.ipv6.conf.all.disable_ipv6=0 \
  -p 127.0.0.1:1080:1080 \
  -e NORDVPN_TOKEN='your-token' \
  ghcr.io/real-uangi/nord-router:latest
```

## 验证

查看连接状态：

```bash
docker exec nord-router nordvpn status
```

通过代理查看出口 IP：

```bash
curl --socks5-hostname 127.0.0.1:1080 https://api.ipify.org
```

返回 IP 应与 `nordvpn status` 中的 VPN 出口一致，并与宿主机直连出口
不同。

公开的 `1080/TCP` 支持 SOCKS5 TCP CONNECT。Dante 配置保留 UDP
规则，但 Docker 没有发布动态 UDP relay 端口，因此不把 UDP
ASSOCIATE 作为本镜像的公开能力。

## 启动与失败行为

s6-overlay 按以下顺序启动服务：

```text
nordvpnd -> nordvpn-connect -> danted
```

token 缺失或无效、NordVPN 设置失败、连接超时，或 `nordlynx` 接口未
就绪时，`nordvpn-connect` 会失败，Dante 不会启动。正常运行中 VPN
掉线时，NordVPN 自动连接负责恢复；恢复前 Kill Switch 应阻止代理泄漏。

容器收到正常退出信号时，s6-overlay 会按依赖关系先停止 Dante，然后在
`nordvpnd` 仍可用时关闭自动连接并执行 `nordvpn disconnect`，最后再
停止 daemon，从而及时释放 NordVPN 连接名额。启动流程中途失败时也会
执行同一清理逻辑。

请使用 `docker stop`、`docker compose down` 等正常停止方式。直接使用
`docker kill --signal KILL`、宿主机断电或进程被强制杀死时，任何容器内
退出钩子都没有机会执行。

## CI/CD

`.github/workflows/release.yml` 在以下情况运行：

- `main` 分支每次 `push`
- 手动 `workflow_dispatch`

工作流会创建并推送格式为 `vYYYY.MM.DD.runN` 的 Git tag，然后构建：

- `linux/amd64`
- `linux/arm64`

并发布：

- `ghcr.io/real-uangi/nord-router:<git-tag>`
- `ghcr.io/real-uangi/nord-router:latest`

## 参考

- [NordVPN 官方 Docker 镜像指南](https://support.nordvpn.com/hc/en-us/articles/20465811527057-How-to-build-the-NordVPN-Docker-image)
- [NordVPN Linux token 登录](https://support.nordvpn.com/hc/en-us/articles/20286980309265-How-to-log-in-to-NordVPN-without-a-GUI-using-a-token)
- [NordVPN Linux CLI 使用说明](https://support.nordvpn.com/hc/en-us/articles/20196094470929-How-to-install-the-NordVPN-app-on-Linux-distributions)
