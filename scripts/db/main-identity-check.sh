#!/usr/bin/env bash
# ============================================================
# main-identity-check.sh — بوابة هوية main.
#
#   ./main-identity-check.sh [--repo PATH] [--base origin/main] [--max-fetch-age-hours 24] [--expect SHA]
#
#   --expect: الـSHA الكانوني لـorigin/main. من غيره البوابة بتعدّي على مرآة قديمة ومطابقة،
#   وده أسوأ من مفيش بوابة. في الـCI مطلوب ومصدره الحدث، مش `git rev-parse` (ده بيطابق نفسه).
#
# ليه: وكيل بنى على فرع محلي اسمه `main` عند كوميت قديم، وكل قياساته بقت غلط.
# السكربت ده بيقيس، **مش بيصلّح** — مابيعملش fetch. في الـCI الـcheckout بـfetch-depth: 0
# بيسحب origin/main طازج؛ في المحلي السكربت بيفحص عمر FETCH_HEAD ويقول «مش قادر أقيس».
#
# الفحوص:
#   1) مراجع git اللي بتقول `main` بلا `origin/`  ⇒ FAIL (سياق git بس، مش أي كلمة main)
#   2) merge-base(HEAD, origin/main) ≠ origin/main  ⇒ FAIL (فرع قديم)
#   3) origin/main مش موجود / مستودع shallow / FETCH_HEAD أقدم من الحد  ⇒ خروج 2
#
# خروج: 0 = سليم · 1 = فشل · 2 = مش قادر يقيس
# ============================================================
set -uo pipefail

REPO=.; BASE=origin/main; MAX_AGE_H=24; EXPECT=""; SELFTEST=0
while [ $# -gt 0 ]; do
  case "$1" in
    --repo) REPO="$2"; shift 2;;
    --base) BASE="$2"; shift 2;;
    --max-fetch-age-hours) MAX_AGE_H="$2"; shift 2;;
    --expect) EXPECT="$2"; shift 2;;
    --selftest) SELFTEST=1; shift;;
    *) echo "unknown: $1" >&2; exit 2;;
  esac
done
# ---------- selftest: البوابة اللي مش بتقيس نفسها مش بوابة ----------
if [ "$SELFTEST" = 1 ]; then
  st_dir=$(mktemp -d); trap 'rm -rf "$st_dir"' EXIT
  st_ok=0; st_bad=0; st_n=0
  st_case() { # $1 المتوقع · $2 الوصف · $3 أوامر بناء الحالة · $4 معاملات إضافية (@self = --expect على origin/main الحقيقي)
    st_n=$((st_n+1)); d="$st_dir/c$st_n"; mkdir -p "$d"
    ( cd "$d" && git init -q . && git -c user.email=a@b -c user.name=a commit -q --allow-empty -m base \
      && git update-ref refs/remotes/origin/main HEAD && eval "$3" ) >/dev/null 2>&1
    extra="${4:-}"
    [ "$extra" = "@self" ] && extra="--expect $(git -C "$d" rev-parse refs/remotes/origin/main)"
    bash "$0" --repo "$d" --max-fetch-age-hours 24 $extra >/dev/null 2>&1; got=$?
    if [ "$got" = "$1" ]; then st_ok=$((st_ok+1)); echo "  ok    $2"
    else st_bad=$((st_bad+1)); echo "  FAIL  $2 (خروج $got، متوقع $1)"; fi
  }
  st_case 0 "فرع متقدم على origin/main = سليم" 'git -c user.email=a@b -c user.name=a commit -q --allow-empty -m ahead'
  st_case 1 "git checkout main بلا origin/ = فشل" 'git -c user.email=a@b -c user.name=a commit -q --allow-empty -m ahead; mkdir -p scripts; echo "git checkout main" > scripts/x.sh'
  st_case 1 "SHA متوقّع مختلف = فشل" 'git -c user.email=a@b -c user.name=a commit -q --allow-empty -m ahead' '--expect 0000000000000000000000000000000000000000'
  st_case 0 "SHA متوقّع مطابق = سليم" 'git -c user.email=a@b -c user.name=a commit -q --allow-empty -m ahead' '@self'
  st_case 2 "مفيش origin/main = مش قادر أقيس" 'git update-ref -d refs/remotes/origin/main'
  echo "[main-identity-check] selftest: $st_ok/$((st_ok+st_bad)) assertions held"
  [ "$st_bad" -eq 0 ] && exit 0 || exit 1
fi

cd "$REPO" 2>/dev/null || { echo "COULD NOT MEASURE: مش لاقي المستودع $REPO" >&2; exit 2; }
git rev-parse --git-dir >/dev/null 2>&1 || { echo "COULD NOT MEASURE: مش مستودع git" >&2; exit 2; }

warn=0; fail=0

# ---------- 3) هل أقدر أقيس؟ ----------
if ! git rev-parse --verify "$BASE" >/dev/null 2>&1; then
  echo "COULD NOT MEASURE: $BASE مش موجود — اعمل fetch (أو fetch-depth: 0 في CI)" >&2; exit 2
fi
if git rev-parse --is-shallow-repository 2>/dev/null | grep -q true; then
  echo "COULD NOT MEASURE: مستودع shallow — merge-base مش موثوق. محتاج fetch-depth: 0" >&2; exit 2
fi
GITDIR=$(git rev-parse --git-dir)
# دليل آخر fetch = أحدث mtime من: FETCH_HEAD · refs/remotes/<base> · packed-refs
last_fetch=""
for f in "$GITDIR/FETCH_HEAD" "$GITDIR/refs/remotes/$BASE" "$GITDIR/packed-refs"; do
  [ -f "$f" ] || continue
  t=$(stat -c %Y "$f")
  if [ -z "$last_fetch" ] || [ "$t" -gt "$last_fetch" ]; then last_fetch=$t; fi
done
if [ -n "$last_fetch" ]; then
  age_s=$(( $(date +%s) - last_fetch ))
  age_h=$(awk -v s="$age_s" 'BEGIN{printf "%.1f", s/3600}')
else
  age_h="none"
fi
base_sha=$(git rev-parse "$BASE")
base_date=$(git log -1 --format=%cI "$base_sha")
echo "== هوية main"
echo "   HEAD      = $(git rev-parse HEAD)"
echo "   $BASE = $base_sha"
echo "   تاريخ الكوميت = $base_date"
echo "   آخر دليل fetch = $age_h ساعة (الحد ${MAX_AGE_H})"

case "$age_h" in
  none) echo "   ⚠ مفيش أي أثر لـfetch — مش عارف المرآة حديثة ولا لأ" >&2; exit 2;;
esac
if awk -v a="$age_h" -v m="$MAX_AGE_H" 'BEGIN{exit !(a>m)}'; then
  echo "COULD NOT MEASURE: آخر fetch عمره $age_h ساعة (الحد ${MAX_AGE_H}) — المرآة قديمة، والقياس عليها بيقيس main قديم" >&2
  exit 2
fi

# تحذير: كوميت origin/main نفسه قديم — ممكن يكون main هادي، وممكن تكون المرآة متأخرة
cd_age_h=$(awk -v d="$(date -d "$base_date" +%s)" -v n="$(date +%s)" 'BEGIN{printf "%.1f", (n-d)/3600}')
if awk -v a="$cd_age_h" 'BEGIN{exit !(a>48)}'; then
  echo "   ⚠ كوميت origin/main عمره $cd_age_h ساعة — إما main هادي أو المرآة متأخرة. اتأكد من GitHub قبل ما تعتمد"
  warn=1
fi

# ---------- 0) لو فيه SHA متوقّع: لازم يطابقه بالحرف ----------
if [ -n "$EXPECT" ]; then
  echo "== مطابقة SHA المتوقّع"
  if [ "$base_sha" = "$EXPECT" ] || [ "$(git rev-parse "${EXPECT}^{commit}" 2>/dev/null)" = "$base_sha" ]; then
    echo "   OK: $BASE = $EXPECT"
  else
    fail=1; echo "   FAIL: $BASE = $base_sha لكن المتوقّع $EXPECT — المرآة مش على اللي إحنا متفقين عليه"
  fi
fi

# ---------- 1) مراجع main في سياق git ----------
echo "== إشارات 'main' في سياق git بلا origin/"
# سياق git بس: checkout/switch/merge/rebase/push/pull/fetch/diff/log --branch/merge-base/rev-parse/reset/compare
PAT='(git[[:space:]]+([a-z-]+[[:space:]]+)*|--branch[= ]|refs/heads/|checkout[[:space:]]+|switch[[:space:]]+)main([^[:alnum:]_.-]|$)'
hits=""
if [ -d .github ] || [ -d scripts ]; then
  # هذا الملف بيحمل أمثلة فاشلة في selftest بتاعه بالحرف، فبيستثني نفسه — أي ملف تاني بيتفحص كله.
hits=$(grep -rnE "$PAT" --include='*.yml' --include='*.yaml' --include='*.sh' --include='*.mjs' --include='*.js' \
           .github scripts 2>/dev/null | grep -v '^\.\?/\?scripts/db/main-identity-check.sh:' \
           | grep -vE 'origin/main|refs/heads/main-|main-[0-9a-f]{6,}' | head -20)
fi
if [ -n "$hits" ]; then
  fail=1; echo "   FAIL: إشارات لازم تبقى origin/main:"; printf '%s\n' "$hits" | sed 's/^/      /'
else
  echo "   OK: مفيش"
fi

# ---------- 2) الفرع مبني على origin/main؟ ----------
echo "== merge-base(HEAD, $BASE) = $BASE ؟"
mb=$(git merge-base HEAD "$BASE" 2>/dev/null)
if [ "$mb" = "$base_sha" ]; then
  echo "   OK: مبني على $(git rev-parse --short "$base_sha")"
else
  fail=1
  echo "   FAIL: merge-base = $(git rev-parse --short "${mb:-none}") ≠ $(git rev-parse --short "$base_sha")"
  echo "         الفرع متفرّع من نقطة قديمة — أي قياس عليه مش على main الحقيقي"
fi

echo "============================================"
if [ "$fail" -eq 0 ]; then echo "PASS: main = origin/main ($(git rev-parse --short "$base_sha")) · المرآة عمرها $age_h ساعة"; exit 0; fi
echo "FAIL"; exit 1
