# Waybill

[English](README.md) · **简体中文**

Waybill 是独立于 GUI 框架的 Racket 软件打包、签名和更新分发库及命令行工具，Rivet 和 Glaze 是首批集成对象。

## 状态

当前源码支持原生安装包及归档构建、签名编排、发布清单验证、安全下载、更新选择及可恢复的文件和目录安装、卸载。持久化更新协调停止应用、健康检查、重启与显式恢复。Rivet 和 Glaze 是集成目标，实际迁移尚未完成验收。原生工具及签名凭据由调用方准备。

参见[架构说明](docs/architecture.md)及[发布验收规范](docs/release-acceptance.md)。

## 安装

从包目录安装（使用新合并的特性前请确认实际安装版本）：

```sh
raco pkg install waybill
```

## 打包及命令行

支持 DEB、RPM、AppImage、Flatpak、Snap、Pacman、MSI、NSIS、MSIX、MSIX Bundle、DMG、组件 PKG 及可移植归档。`raco waybill --help` 列出校验、下载及全部 13 个打包与归档构建命令。库接口位于 `waybill/packaging/`。

### Agent 命令行接口

`raco waybill --json capabilities` 提供带版本的机器可读命令能力描述。`--json verify` 与 `--json download` 沿用位置参数；`--json request` 从标准输入读取有界 JSON 请求。JSON 模式输出单个结果对象、稳定错误码与退出码，不暴露原生异常文本。使用 `--json-events` 可按行获取下载进度与最终结果，普通 JSON 模式仍仅输出单个结果。`--json build-archive ROOT DESTINATION FORMAT LAYOUT` 支持结构化归档构建，需预装原生 tar/zip 工具并提供可信输入；全部 12 个原生安装包构建命令也支持 `--json` 或 `--json-events`，参数与原 CLI 一致，能力发现提供工具依赖与枚举约束。保留原有人类可读接口。使用 `raco waybill --json doctor` 只读探测工具是否可找到，并按格式和策略列出缺失工具；不会执行工具，也不代表构建资格已验证。`--json verify-envelope ENVELOPE KEY_ID PUBLIC_KEY_FILE MAX_BYTES` 使用显式指定的 32 字节 Ed25519 公钥验证签名清单；`--json sign-gpg ARTIFACT DESTINATION KEY [--homedir DIRECTORY]` 使用预先配置的 GPG 签名凭据，不接收口令或私钥字节。`--json sign-authenticode` 与 `--json sign-notarize-dmg` 使用预配置证书存储或钥匙串身份并复用原生签名验证和暂存机制；doctor 同时报告签名工具可用性，但不验证凭据。机器模式单文件安装和卸载要求可信大小、摘要及显式停机确认，替换还需旧文件的大小和摘要；`--json update-status DESTINATION` 只读检查更新日志和事务标记，不执行恢复。`--json recover-file DESTINATION quiescent absent` 或 `quiescent SIZE SHA256` 在原始单文件事务恢复前验证预期存留状态；带生命周期日志的恢复仍由产品方协调。`--json verify-directory ROOT SHA256 MAX_BYTES` 验证有界 plain-tree-v1 目录摘要，覆盖路径、目录、普通文件内容及基础权限位；拒绝链接及特殊文件，不等同于完整应用 bundle 认证。机器模式 `install-directory`、`uninstall-directory` 和 `recover-directory` 使用可信 plain-tree-v1 摘要、显式停机确认与共享事务锁；安装在验证后接管已准备的同级目录。两种安装命令均可使用 `--probe EXECUTABLE SIZE SHA256 TIMEOUT_SECONDS [ARG ...]` 在提交事务前执行可信短时健康探针。参见 [Agent CLI 协议](docs/agent-cli.md)。

## API

`download-artifact!` 通过 HTTPS 获取制品；`receive-artifact!` 接收调用者提供的输入端口；`verify-artifact!` 校验现有文件。调用者负责认证元数据，提供大小、SHA-256 和可选签名验证回调。回调返回 `#f` 或抛出异常时拒绝制品。通过全部验证后才替换目标文件。HTTPS 制品下载拒绝存在歧义或不受支持的响应头；若声明 Content-Length，必须在执行数据回调前与已认证大小一致，实际大小及摘要仍需验证。访问私有 HTTPS 服务时，可通过库的 `#:trusted-ca-file` 参数，或在 `raco waybill download HTTPS_URL FILE SIZE SHA256 MAX_BYTES` 后追加 `--ca-file PEM_FILE`。指定的 PEM 根证书仅替代本次下载的默认信任根，证书及主机名验证仍为强制要求。HTTPS 下载还支持 `#:connect-timeout-seconds`，限制每一跳连接及响应头阶段，默认 `#f`，独立于传输停滞与总超时。停滞超时必须为有限正数秒，总超时必须为有限正数秒或 `#f`；非法参数在创建暂存文件或访问网络前被拒绝。参见[超时说明](docs/https-connection-deadline.md)。`waybill/manifest/ed25519` 提供签名发布清单验证；`waybill/channel` 和 `waybill/selection` 提供版本资格及制品选择，调用方必须先认证发布清单。

`verify-ed25519-envelope` 与 `verify-signed-envelope` 均支持 `#:maximum-bytes`（正精确整数，默认 4 MiB），用于限制整个编码后的签名清单。超限时在查找公钥、验证签名或解析载荷前拒绝输入；输入端口及 I/O 超时由调用方管理。

### 结构化传输错误

Waybill 主动报告的传输失败提供稳定的操作、原因及可选 HTTP 状态字段，可通过 `exn:fail:waybill:transfer?` 及其访问器获取。原有错误文本及 `exn:fail?` 处理方式保持兼容；原生 TLS、文件系统与调用方回调异常不重新分类。实现重试前请参见[传输错误](docs/transfer-errors.md)。

接收、下载及元数据获取均支持 `#:cancel-evt`（默认 `#f`），应使用持续就绪的事件，例如 `semaphore-peek-evt`。观察到取消后报告结构化 `cancelled` 异常，并阻止制品发布。参见[取消语义](docs/transfer-cancellation.md)。

`call-with-transfer-retry` 是显式启用的有限重试封装，用于可重复执行的有界传输。它限制尝试次数、限制指数退避时间、支持取消事件，仅重试结构化超时及指定 HTTP 状态（408、502、504；429/503 必须有有效 Retry-After）。服务器等待时间超过上限时不提前重试。参见[重试策略](docs/transfer-retry.md)。

### 有界元数据获取

`fetch-https-bytes` 将小型元数据获取为不可变字节串，要求指定 `#:maximum-bytes`，并提供有限的连接、传输停滞及总超时。每次重定向均强制 HTTPS 及主机名验证。校验声明的响应长度与实际接收长度，拒绝歧义或不支持的传输编码。返回字节不代表签名清单已经认证，调用方仍须验证签名后再解析。参见[有界元数据获取](docs/bounded-metadata-fetch.md)。

`fetch-https-file!` 将有界辅助文件流式写入私有暂存目录，检查响应长度、可选可信 SHA-256 与调用方验证后才替换目标。可通过 `#:validate-headers` 在复制响应体前执行产品自有响应头策略。必须显式指定 `#:sha256`（未认证元数据使用 `#f`）。不能替代已认证制品下载。参见[有界文件获取](docs/bounded-file-fetch.md)。

### 非包管理器管理的安装与更新

| 模块 | 接口 |
| --- | --- |
| `waybill/install/transaction` | `install-file!`、`uninstall-file!`、`recover-file-install!` |
| `waybill/install/directory` | `install-directory!`、`uninstall-directory!`、`recover-directory-install!` |
| `waybill/install/process` | `run-health-check!` |
| `waybill/install/update` | `apply-file-update!`、`apply-directory-update!` |
| `waybill/install/journaled-update` | `apply-journaled-file-update!`、`apply-journaled-directory-update!`、`pending-update-phase`、`recover-journaled-update!` |

调用方负责信任策略、进程控制、实际安装版本认证及可信父目录。目录安装会消耗预先准备的同级目录。遵循协议的操作使用统一持久锁；持久化更新在停止应用前拒绝非法安装源及冲突事务，未完成的持久化更新必须先恢复。原生包管理器保留其管理软件的更新、卸载职责。参见[健康检查](docs/process-health-check.md)、[生命周期编排](docs/update-lifecycle.md)及[持久化恢复](docs/persistent-update-intent.md)。事务支持进程中断恢复，不保证断电持久性。

### 同级发布制品 URL

`waybill/release-url` 提供 `release-sibling-url`，从调用方批准的 HTTPS 发布文件 URL 和单个非保留字符文件名生成同级制品 URL。保留解析后的源站及目录，移除查询参数和片段，拒绝有歧义的路径组件。此接口不认证元数据，也不限制后续网络重定向。参见[同级发布制品 URL](docs/release-sibling-url.md)。

## 从源码开发

克隆本仓库，在仓库根目录运行以下命令：

```sh
raco pkg install --auto --no-docs --name waybill --link "$PWD"
raco test -p waybill
raco setup --doc-index --check-pkg-deps --pkgs waybill
```

CI 使用 Racket 9.0 和 9.3，在 Linux、macOS 和 Windows 上运行测试，并通过 DEB、RPM、NSIS、MSI、MSIX、DMG、PKG 原生制品测试补充库级验证。制品验收不等同于实际产品安装升级、签名或公证兼容性验收。反馈入口见[贡献指南](CONTRIBUTING.md)和[安全政策](SECURITY.md)。

## 许可证

[MIT](LICENSE)。
