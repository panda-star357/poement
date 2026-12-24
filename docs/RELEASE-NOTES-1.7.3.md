# Poement 1.7.3 · 私人诗库与诗摘 / Private library and excerpts

## 中文

- **保护私人诗库**。添加或导入诗作时，无法解析的私人诗库不会再被当成空库覆盖。恢复备份前会为现有文件保留原始字节快照，即使文件已经损坏。
- **检查外部修改**。保存前核对私人诗库、诗摘、隐藏和排除偏好及回收站的文件内容。删除诗摘和撤销删除时，如果发现文件已经变化，会停止这次操作。请重新加载诗库并核对最新内容后再操作。
- **改进导入反馈**。格式错误的 JSON 文件会被跳过并提示原因。若诗作已经入库但撤销记录保存失败，会明确提醒，请勿重复导入。
- **修正测试时钟**。自动化测试覆盖诗摘创建满 7 天和展示后满 30 天的边界。轮播规则、公版诗库和文件格式保持不变。

支持 macOS 14 及以上版本，兼容 Apple Silicon 和 Intel。应用使用 ad-hoc 签名，安装包未使用 Developer ID 签名，未经 Apple 公证。请核对发布页的 `SHA256SUMS.txt`。详见[安装说明](INSTALL.md)。

## English

- **Private library**. Adding or importing poems now rejects malformed library data instead of treating it as empty. Restoring a backup preserves a byte-for-byte snapshot of the existing file, even if it is damaged.
- **External edits**. Poement compares file contents before saving the private library, excerpts, hidden and excluded preferences, and trash. If the excerpt file changed before deletion or undo, reload the library and review the latest contents before retrying.
- **Imports**. Invalid JSON files are skipped with an explanation. If the poems were saved but the undo record could not be saved, a warning explains why you should avoid importing the same batch again.
- **Tests**. A fixed test clock covers the seven-day age and thirty-day cooldown boundaries. Rotation rules, the public collection and file formats are unchanged.

Requires macOS 14 or later on Apple Silicon or Intel. The app is ad-hoc signed. Installers have no Developer ID signature or Apple notarization. Check `SHA256SUMS.txt` on the release page. See the [installation guide](INSTALL.md).
