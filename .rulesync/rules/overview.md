---
root: true
targets: ["*"]
description: "Shared enterprise engineering rules"
---
## Engineering Conventions (Managed by `xzhi sync` / `rulesync`)

- **Zero governance intrusion**: Do not add governance plugins or dependencies (`spotless`, `pmd`, `archunit`, `enforcer`) to business `pom.xml`.
- **Verification before done**: Run targeted checks and tests before finishing; treat `UNCOVERED` and `ERROR` honestly (never claim pass when a check was skipped or missing tools).
- **Formatting**: Use `xzhi fix --dry-run` to preview Java formatting changes; do not auto-stage modified files without explicit review.
- **Secrets**: Never commit secrets, tokens, or plaintext credentials; never bypass `gitleaks` with inline allow comments.
- **Knowledge boundary**: Dynamic experience hints (for example from a knowledge platform via read-only MCP) are advisory only; Git, ADRs, OpenAPI/RPC definitions, and DDL are authoritative.
