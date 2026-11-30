#!/usr/bin/env bash
# Verify the sidecar from a different directory without development overrides.
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 <Flutter Linux release bundle>" >&2
  exit 2
fi
bundle=$(cd "$1" && pwd)
qpdf="$bundle/qpdf"
[[ -x "$qpdf" ]] || { echo "Missing executable: $qpdf" >&2; exit 1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
unset LD_LIBRARY_PATH QPDF_PATH PDFIUM_PATH
cd "$tmp"

"$qpdf" --version
# A valid one-page PDF exercises encrypted page traversal as well as the CLI.
printf '%s' 'JVBERi0xLjQKMSAwIG9iago8PCAvVHlwZSAvQ2F0YWxvZyAvUGFnZXMgMiAwIFIgPj4KZW5kb2JqCjIgMCBvYmoKPDwgL1R5cGUgL1BhZ2VzIC9LaWRzIFszIDAgUl0gL0NvdW50IDEgPj4KZW5kb2JqCjMgMCBvYmoKPDwgL1R5cGUgL1BhZ2UgL1BhcmVudCAyIDAgUiAvTWVkaWFCb3ggWzAgMCA1OTUgODQyXSAvUmVzb3VyY2VzIDw8ID4+IC9Db250ZW50cyA0IDAgUiA+PgplbmRvYmoKNCAwIG9iago8PCAvTGVuZ3RoIDQgPj4Kc3RyZWFtCnEgUQplbmRzdHJlYW0KZW5kb2JqCnhyZWYKMCA1CjAwMDAwMDAwMDAgNjU1MzUgZiAKMDAwMDAwMDAwOSAwMDAwMCBuIAowMDAwMDAwMDU4IDAwMDAwIG4gCjAwMDAwMDAxMTUgMDAwMDAgbiAKMDAwMDAwMDIxOSAwMDAwMCBuIAp0cmFpbGVyCjw8IC9TaXplIDUgL1Jvb3QgMSAwIFIgPj4Kc3RhcnR4cmVmCjI3MQolJUVPRgo=' | base64 --decode > original.pdf
printf '%s\n' --encrypt pdflibre-smoke pdflibre-owner 256 -- \
  original.pdf encrypted.pdf > encrypt.args
"$qpdf" @encrypt.args
if "$qpdf" --check encrypted.pdf > locked.log 2>&1; then
  echo 'Encrypted PDF unexpectedly opens without a password' >&2
  exit 1
fi
"$qpdf" --password=pdflibre-smoke --check encrypted.pdf
"$qpdf" --password=pdflibre-smoke --decrypt encrypted.pdf decrypted.pdf
"$qpdf" --object-streams=generate decrypted.pdf optimized.pdf
"$qpdf" --check optimized.pdf
echo 'Portable qpdf encryption/decryption/optimization checks passed.'
