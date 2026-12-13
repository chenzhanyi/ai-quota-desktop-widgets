# Zstandard 1.5.7（僅解碼器）

用於任務膠囊唯讀解析 DeepSeek Harness 的 `session.v4.jsonl.zstd` 增量紀錄。

- 來源：https://github.com/facebook/zstd/archive/refs/tags/v1.5.7.tar.gz
- SHA-256：`37d7284556b20954e56e1ca85b80226768902e2edabd3b649e9e72c0c9012ee3`
- 只收錄 `lib/zstd.h`、`lib/zstd_errors.h`、`lib/common` 與 `lib/decompress` 的 C 原始碼（不含 x86 組語）。
- 由 `build.sh` 以 `clang` 編成靜態庫並連結，建置時不需網路。授權見 `LICENSE`（BSD），隨 App 放在 `Contents/Resources/Capsule/Zstandard-LICENSE.txt`。
