#!/usr/bin/env bash
# package_scope_guard.sh — نطاق الحزمة: الاتصال ده والمعاملة دي، ومش أي حاجة تانية.
#
# الحزمة بتتنفذ في نداء psql واحد، على اتصال واحد، جوه معاملة واحدة — والاتنين هما
# اللي اتحقق منهم (target_guard.sh قبل، target_assert.sql جوه). الملف ده بيفرض النطاق
# ده على محتوى الحزمة: أي حاجة تقدر تخرج من الاتصال أو من المعاملة، أو تشغّل برنامج
# على السيرفر، بتترفض **قبل أي اتصال** (كود 2).
#
# ليه إلزام مش توثيق: `--single-transaction` مش بيمنع `\connect`. psql بيقفل الجلسة
# ويفتح غيرها، وكل اللي بعد السطر ده بيبقى برّه المعاملة اللي اتأكدنا منها — يعني
# الحاجز بيثبت حاجة والتنفيذ بيحصل على حاجة تانية. نفس الكلام على `\!` و`COPY …
# FROM PROGRAM` (بيشغّلوا برنامج على السيرفر) و`dblink`/`postgres_fdw` (اتصال تاني
# من جوه القاعدة) و`SET ROLE`/`SET SESSION AUTHORIZATION` (هوية تانية غير اللي
# اتأكدنا منها).
#
# الحد المعروف: الفحص نصّي على مستوى السطر (تعليقات وأوامر psql)، مش محلّل SQL.
# الحكم النهائي يفضل في القاعدة: سطر السجل لازم يطابق الوجهة المعتمدة (target_assert.sql
# بيثبتها في المعاملة، وmigration_log_stamp بيرفض أي سطر سجل يخالفها).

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
  hit=$(grep -nEi '\b(dblink|dblink_connect|dblink_exec|postgres_fdw)\b|\bfrom[[:space:]]+program\b|\bprogram[[:space:]]+'"'"'|\bpg_read_(binary_)?file[[:space:]]*\(|\bpg_ls_dir[[:space:]]*\(|\blo_(import|export)[[:space:]]*\(' "$f" | head -1)
  [ -n "$hit" ] && package_scope_refuse "الحزمة بتفتح اتصال تاني أو بتشغّل برنامج أو بتلمس ملفات السيرفر: $hit"

  # ٣) تغيير الهوية اللي الحاجز اتأكد منها.
  hit=$(grep -nEi '^[[:space:]]*(set[[:space:]]+(session[[:space:]]+)?authorization|set[[:space:]]+role|reset[[:space:]]+role)\b' "$f" | head -1)
  [ -n "$hit" ] && package_scope_refuse "الحزمة بتغيّر هوية الجلسة: $hit"

  # ٤) أي أمر psql تاني مش معروف: القائمة المسموحة صريحة، والمجهول بيترفض.
  hit=$(grep -nE '^[[:space:]]*\\' "$f" | grep -vEi '^[0-9]+:[[:space:]]*\\(set|echo|qecho|timing|pset|if|elif|else|endif|gexec|g|gx|watch|warn|unset|encoding|connect_failed|prompt)\b' | head -1)
  [ -n "$hit" ] && package_scope_refuse "أمر psql مش في القائمة المسموحة: $hit"

  return 0
}
