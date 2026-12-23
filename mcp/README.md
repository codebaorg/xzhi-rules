# Read-Only MCP Catalog (`mcp/`)

`catalog.json` 是由 **`xzhi sync`** 按客户端 schema（Claude Code / Codex）渲染的受控只读 MCP 清单。

## 约束

- **Phase 2 仅限高频只读刚需**：如 DDL/表结构查询、接口契约查询、`受控知识平台` 经验线索查询。
- **严禁明文密钥 / Token**：仅允许 `${ENV_VAR}` 环境变量占位符与受控内网地址模板；个人凭据通过环境变量或系统 Keychain 注入。
- **保留人工配置**：`xzhi sync` 仅管理本清单声明的受控节点，不得覆盖或删除用户自行配置的其他 MCP。
- **`受控知识平台` 边界**：`受控知识平台` 在服务端 Scope 隔离未经内网实测证实前，禁用跨域检索与自动写入。
