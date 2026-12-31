#!/bin/bash
export PATH=/home/sandbox/.local/lib/python3.10/site-packages/pgserver/pginstall/bin:$PATH
DB=nazra_clean; P="psql -h 127.0.0.1 -p 5434 -U postgres -d $DB -X -tA -q"
$P -f /workspace/h08b/h08b-rollback-v3.sql >/dev/null 2>&1
$P -f /workspace/h08b/20261228203001_h08b_void_invoice_idempotent.sql >/dev/null 2>&1
echo "الفهرس: $($P -c "select count(*) from pg_indexes where indexname='uq_journals_invoice_void_once'")"
INV=$($P -c "select i.id from invoices i where i.status='approved' and exists (select 1 from journals j where j.source_type='invoice' and j.source_id=i.id) and not exists (select 1 from payments p where p.invoice_id=i.id) and not exists (select 1 from journals j2 where j2.source_type='invoice_void' and j2.source_id=i.id) limit 1")
echo "INV=$INV"
echo "--- ١) جلستان متزامنتان"
$P -c "begin; select void_invoice('$INV','A') as a; select pg_sleep(3); commit;" >/tmp/v3-a.log 2>&1 &
sleep 0.7
echo -n "  ب: "; $P -c "select void_invoice('$INV','B') as b;" 2>&1 | head -3 | tr '\n' ' '
wait
echo; echo "  أ: $(grep -o '\"success\": true' /tmp/v3-a.log | head -1)"
echo "  قيود invoice_void = $($P -c "select count(*) from journals where source_type='invoice_void' and source_id='$INV'")"
echo "  سطور العكس = $($P -c "select count(*) from journal_entries je join journals j on j.id=je.journal_id where j.source_type='invoice_void' and j.source_id='$INV'")"
echo "--- ٢) إعادة محاولة بعد النجاح (تتابع)"
echo -n "  "; $P -c "select void_invoice('$INV','C') as c;" 2>&1 | head -3 | tr '\n' ' '
echo; echo "  قيود invoice_void = $($P -c "select count(*) from journals where source_type='invoice_void' and source_id='$INV'")"
