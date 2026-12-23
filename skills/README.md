# Enterprise Skills (`skills/`)

此目录存放由 **`xzhi sync`** 按端（Claude Code / Codex）分发的企业自定义 Skills 单源定义。

## 目录约定

```text
skills/
└── <skill-id>/
    ├── SKILL.md       # 必需：指令正文与触发说明
    ├── meta.json      # 必需：owner、version、clients、risk_level 等元数据
    └── references/    # 可选：只读参考资料
```

## 准入约束

- **默认仅文档/指令型 Skill**：如需附带可执行脚本，必须经过安全白名单审批并在 `meta.json` 中显式标记。
- **确定性资产放 Git，不放 `受控知识平台`**：所有 Skill 必须走 PR 评审、带版本与 SHA-256（打包时自动写入 `rules-manifest.json`）并支持原子回滚。
- **严禁含明文密钥或写死个人路径**。
