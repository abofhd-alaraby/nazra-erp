#!/usr/bin/env bash
# checkout_proof.sh — إثبات إن اللي بيتنفذ هو الرأس المعلن، مش رأس تاني.
#
# الاستخدام: checkout_proof.sh <expected_head_sha> [repo_path]
#            أو NAZRA_EXPECTED_HEAD
#
# بيرفض (2) لو: مفيش رأس معلن · git مش متاح · مفيش HEAD · الرأس مختلف · الشجرة فيها
# تغييرات غير مثبتة. «مش قادر أثبت» = رفض، مش تعدية.
set -uo pipefail
EXPECTED="${1:-${NAZRA_EXPECTED_HEAD:-}}"
REPO="${2:-$(cd "$(dirname "$0")/../.." && pwd)}"

if [ -z "$EXPECTED" ]; then
  echo "REFUSED (checkout): مفيش رأس معلن (وسيط أو NAZRA_EXPECTED_HEAD) — مش قادر أثبت إيه اللي بيتنفذ."
  exit 2
fi
case "$EXPECTED" in
  *[!0-9a-f]*) echo "REFUSED (checkout): الرأس المعلن مش sha نصّه hex: '$EXPECTED'"; exit 2 ;;
esac
[ "${#EXPECTED}" -eq 40 ] || { echo "REFUSED (checkout): الرأس المعلن لازم 40 حرف، والمدخل ${#EXPECTED}."; exit 2; }

command -v git >/dev/null 2>&1 || {
  echo "REFUSED (checkout): git مش متاح — مش قادر أثبت الرأس، ومفيش تعدية بلا إثبات."; exit 2; }

HEAD_SHA=$(git -C "$REPO" rev-parse --verify HEAD 2>/dev/null) || {
  echo "REFUSED (checkout): مفيش HEAD في '$REPO' — مش قادر أثبت الرأس."; exit 2; }

if [ "$HEAD_SHA" != "$EXPECTED" ]; then
  echo "REFUSED (checkout): HEAD=$HEAD_SHA والمعلن=$EXPECTED — مش نفس الشجرة."
  exit 2
fi

DIRTY=$(git -C "$REPO" status --porcelain 2>/dev/null | head -1)
if [ -n "$DIRTY" ]; then
  echo "REFUSED (checkout): الشجرة فيها تغييرات غير مثبتة: $DIRTY"
  exit 2
fi

echo "OK checkout: HEAD=$HEAD_SHA (مطابق للمعلن، والشجرة نظيفة)"
