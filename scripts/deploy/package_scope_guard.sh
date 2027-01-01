#!/usr/bin/env bash
# package_scope_guard.sh — نطاق الحزمة: الاتصال ده والمعاملة دي، ومش أي حاجة تانية.
#
# الحزمة بتتنفذ في نداء psql واحد، على اتصال واحد، جوه معاملة واحدة بيفتحها الرانر.
# الملف ده بيفرض النطاق ده على محتوى الحزمة **قبل أي اتصال** (كود 2): أي حاجة تقدر
# تخرج من الاتصال أو من المعاملة، أو تشغّل برنامج على السيرفر، بتترفض.
#
# حد الضمان: الفحص ده **بيمنع الصيغ المعروفة**، ومش بيثبت إن الحزمة مش قادرة.
#
# ليه إلزام: `\connect` بيقفل الجلسة ويفتح غيرها، وكل اللي بعده بيبقى برّه المعاملة
# اللي اتأكدنا منها. والحزمة بقت بتتنفذ جوه DO/EXECUTE، فأوامر psql مش SQL أصلًا.

package_scope_refuse() {
  echo "REFUSED (scope): $*" >&2
  echo "  الحزمة بتتنفذ على الاتصال اللي اتحقق منه وفي معاملته بس — اللي بيخرج منهم بيترفض قبل أي اتصال." >&2
  exit 2
}

package_scope_assert() {
  local f="${1:-}" hit
  [ -n "$f" ] && [ -f "$f" ] || package_scope_refuse "مفيش ملف حزمة أفحصه."

  # ١) أوامر psql اللي بتغيّر الاتصال أو بتقرا/بتكتب ملفات أو بتشغّل الشِل.
  hit=$(grep -nEi '^[[:space:]]*\\(c|connect|i|ir|include|o|out|!|lo_import|lo_export)([[:space:]]|$)' "$f" | head -1)
  [ -n "$hit" ] && package_scope_refuse "أمر psql بيخرج من الاتصال أو من المعاملة: $hit"

  # ٢) SQL بيفتح اتصال تاني، أو بيشغّل برنامج، أو بيقرا/بيكتب ملفات على السيرفر.
  hit=$(grep -nEi '\b(dblink|dblink_connect|dblink_exec|postgres_fdw)\b|\bfrom[[:space:]]+program\b|\bpg_read_(binary_)?file[[:space:]]*\(|\bpg_ls_dir[[:space:]]*\(|\blo_(import|export)[[:space:]]*\(' "$f" | head -1)
  [ -n "$hit" ] && package_scope_refuse "الحزمة بتفتح اتصال تاني أو بتشغّل برنامج أو بتلمس ملفات السيرفر: $hit"

  # ٣) تغيير الهوية اللي الحاجز اتأكد منها.
  hit=$(grep -nEi '^[[:space:]]*(set[[:space:]]+(session[[:space:]]+)?authorization|set[[:space:]]+role|reset[[:space:]]+role)\b' "$f" | head -1)
  [ -n "$hit" ] && package_scope_refuse "الحزمة بتغيّر هوية الجلسة: $hit"

  # ٤) أي أمر psql تاني: الحزمة مش سكربت psql خلاص، بقت بتتنفذ جوه DO/EXECUTE.
  hit=$(grep -nE '^[[:space:]]*\\' "$f" | head -1)
  [ -n "$hit" ] && package_scope_refuse "أمر psql جوه حزمة بتتنفذ في DO/EXECUTE: $hit"

  return 0
}
