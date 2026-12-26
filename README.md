# xzhi-rules

企业级 **`xzhi` 规则包（Rules Pack）**独立仓库，与工具运行包 [`codebaorg/xiezhi`](https://github.com/codebaorg/xiezhi) 彻底解耦。

变更规则、格式化规约、架构分层定义、`AGENTS.md` 受控模板、自定义 Skills 或只读 MCP 清单时，**无需重打 `xzhi` 二进制或精简 JRE 21，也无需修改任何业务仓 `pom.xml`**。

## 目录结构

```text
xzhi-rules/
├── pmd/ruleset.xml                  # PMD 7.x 静态检查规则集
├── spotless/eclipse-formatter.xml   # Eclipse Formatter XML（spotless-cli 读取）
├── archunit/
│   ├── default-rules.json           # 配置驱动的 DDD 分层与包环规则
│   └── binding-policy.json          # 允许仓级绑定的包前缀白名单
├── gitleaks/
│   ├── default.toml                 # 默认密钥扫描规则
│   └── approved.ignore              # 批准的忽略项（初始为空）
├── rulesync.jsonc                   # rulesync v55.0.0 默认同步配置（禁 hooks/permissions）
├── .rulesync/
│   ├── rules/overview.md            # 共享工程规约正文（由 xzhi sync 分端生成围栏）
│   ├── mcp.json                     # 只读 MCP 清单（严禁明文密钥，仅 ${ENV_VAR} 占位符）
│   └── skills/                      # 可选：企业自定义 Skills（按 rulesync 目录规范添加）
├── scripts/
│   └── package-rules-pack.sh        # 本地打包脚本（生成 rules-manifest.json + tar.gz + sha256）
└── .github/workflows/
    └── release.yml                  # 打 tag 自动打包并发布到 GitHub Releases
```

## 安全与治理约定

- **确定性资产放本仓，动态经验放受控知识平台**：PMD / Formatter / ArchUnit / Gitleaks / `.rulesync/` 全部走 Git PR 评审与版本锁定；受控知识平台仅通过只读 MCP 提供经验线索与指针，不作为规则或配置权威源。
- **全部切换至 `rulesync v55.0.0`**：原 `sync/`、`skills/`、`mcp/` 自研目录已退役（旧版客户端继续锁定 `v2026.12.2-rc.1` 或更早版本）。`rulesync.jsonc` 保持 `hooks: false`、`permissions: false` 与三项 `preserve*` 开关为 `true`，且使用严格 JSON 语法以便打包校验。
- **严禁提交明文密钥/Token**：`.rulesync/mcp.json` 与 Skills 内容由 PR Review 和 Gitleaks 提交检查把关，仅允许 `${ENV_VAR}` 占位符与受控端点模板。
- **平滑替换**：新增规则默认 `warn`；`Formatter XML` 变更默认仅针对新增/改动 `.java`；修改 `ArchUnit` 的 `rule_id` 或匹配语义时必须显式迁移基线分片。
- **CI 锁定具体版本与摘要**：受保护 CI 必须固定具体 `rules_version`；开发机通过 `xzhi rules`（原子软链 `/opt/xzhi/rules/current` 或 Windows `state.json`）跟进并支持回滚。

## 本地打包

```sh
./scripts/package-rules-pack.sh \
  --version 2026.12.2 \
  --min-xzhi-version 0.4.0 \
  --out ./dist
```

产出：
- `dist/xzhi-rules-2026.12.2.tar.gz`（内含 `rules-manifest.json` 及全部受控资产）
- `dist/xzhi-rules-2026.12.2.tar.gz.sha256`

## 自动发版

推送版本标签（如 `git tag v2026.12.2-rc.2 && git push origin v2026.12.2-rc.2`）后，GitHub Actions 会自动调用 `scripts/package-rules-pack.sh` 并发布到 GitHub Releases。若内网无法直连 GitHub，将 Release 产物单向镜像至内网制品库（Nexus/Artifactory）即可。

## Repository bindings (requires xzhi 0.4.0)

`archunit/binding-policy.json` declares exact package prefixes that may bind to
repository-confirmed base/domain/service/infra roles. The runner preserves static
forbidden dependencies and policy switches; repository bindings cannot replace
policy or disable checks. `gitleaks/default.toml` extends the bundled scanner's
default detection rules; `gitleaks/approved.ignore` starts without suppressions.

A candidate tag such as `v2026.12.2-rc.1` carries final-version `2026.12.2` asset
filenames and manifest version, allowing promotion of identical policy bytes.
Old clients are refused by `min_xzhi_version: 0.4.0`.
