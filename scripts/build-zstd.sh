#!/usr/bin/env bash
# Build only the decompressor into the caller's private build directory.
set -euo pipefail
ZSTD_SRC="$(cd "$(dirname "$0")/../ThirdParty/zstd/lib" && pwd)"
ZSTD_OBJ="${1:?output directory required}"
mkdir -p "$ZSTD_OBJ"
for unit in common/debug common/entropy_common common/error_private common/fse_decompress common/pool \
            common/threading common/xxhash common/zstd_common decompress/huf_decompress decompress/zstd_ddict \
            decompress/zstd_decompress decompress/zstd_decompress_block; do
  clang -c -O2 -arch arm64 -mmacosx-version-min=14.0 -fvisibility=hidden \
    -DZSTD_DISABLE_ASM=1 -DZSTD_LEGACY_SUPPORT=0 -DXXH_NAMESPACE=ZSTD_ \
    -I"$ZSTD_SRC" -I"$ZSTD_SRC/common" "$ZSTD_SRC/$unit.c" -o "$ZSTD_OBJ/${unit//\//_}.o"
done
libtool -static -o "$ZSTD_OBJ/libzstd.a" "$ZSTD_OBJ"/*.o 2>/dev/null
