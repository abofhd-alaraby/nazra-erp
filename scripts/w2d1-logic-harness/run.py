import os, subprocess, sys, json, re
# (مراجعة 101) الهارنس ده بيعدّل بيانات. بيمشي بنفس عقد التجهيز: التوكن بيتولّد برّه،
# والقاعدة لازم تكون اسمها w2d1_<التوكن> — يعني اتعملت في التشغيل ده. غير كده مفيش كتابة.
TOKEN = os.environ.get("W2D1_TOKEN", "")
DBNAME = os.environ.get("W2D1_DB", "w2d1_" + TOKEN if TOKEN else "")
if not TOKEN or not re.fullmatch(r"[A-Za-z0-9_-]{8,64}", TOKEN):
    sys.exit("W2D1 harness: مفيش W2D1_TOKEN صالح — مفيش تشغيل")
if DBNAME != "w2d1_" + TOKEN:
    sys.exit(f"W2D1 harness: القاعدة {DBNAME} مش w2d1_{TOKEN} — مفيش تشغيل")
PSQL=["psql","-h","/tmp","-p","55432","-U","postgres","-d",DBNAME,"-X","-q","-tA","-f","-"]
TA="11111111-1111-1111-1111-111111111111"; TB="22222222-2222-2222-2222-222222222222"
U="aaaaaaaa-0000-0000-0000-000000000001"; C="88888888-0000-0000-0000-000000000001"
PA="99999999-0000-0000-0000-000000000001"; PB="99999999-0000-0000-0000-000000000002"; PC="99999999-0000-0000-0000-000000000003"
def inv(i,n,status,approval,total,created="now()",tenant=TA):
    return (f"insert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id,created_at) "
            f"values ('{i}','{n}','{status}','{approval}','{tenant}',{total},{total},'{C}',{created});")
def item(inv_id,prod,qty,price,tenant=TA):
    return (f"insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) "
            f"values (gen_random_uuid(),'{inv_id}','{prod}',{qty},{price},{price},'{tenant}');")
def call(extra):
    sql=f"begin; {extra} set local role authenticated; select set_config('request.jwt.claim.sub','{U}',true); select public.get_dashboard_overview()::text; rollback;"
    out=subprocess.run(PSQL,input=sql,capture_output=True,text=True)
    line=[l for l in out.stdout.strip().split("\n") if l.startswith("{")]
    if not line: return {"_err":(out.stderr.strip().split("\n")[-1] if out.stderr.strip() else "no payload")}
    return json.loads(line[-1])
def show(name,p):
    if "_err" in p: print(f"{name:32} ERROR: {p['_err'][:110]}"); return
    i=p.get("integrity",{})
    print(f"{name:32} margin={p.get('gross_margin_value')!s:8} pct={p.get('gross_margin_pct')!s:6} suspect={i.get('suspect_rows')} code={i.get('code')} partial={i.get('partial_fields')}")
CLEAN=inv("33333333-0000-0000-0000-0000000000d1","C","paid","approved",10)+item("33333333-0000-0000-0000-0000000000d1",PA,1,10)
show("T3  نظيف معتمد",call(CLEAN))
show("T2  مشتبه معتمد هذا الشهر",call(CLEAN+inv("33333333-0000-0000-0000-0000000000d2","S","paid","approved",10)+item("33333333-0000-0000-0000-0000000000d2",PB,1,10)))
show("T7a مشتبه معتمد قبل شهرين",call(CLEAN+inv("33333333-0000-0000-0000-0000000000d3","S2","paid","approved",10,"now() - interval '2 months'")+item("33333333-0000-0000-0000-0000000000d3",PB,1,10)))
show("T7b مشتبه غير معتمد",call(CLEAN+inv("33333333-0000-0000-0000-0000000000d4","S3","pending","pending",10)+item("33333333-0000-0000-0000-0000000000d4",PB,1,10)))
show("T8  بند شركة تانية (مقام)",call(CLEAN+inv("33333333-0000-0000-0000-0000000000e1","D","paid","approved",100)+item("33333333-0000-0000-0000-0000000000e1",PA,1,100,TB)))
show("T9  تكلفة معروفة (4)",call(inv("33333333-0000-0000-0000-0000000000e2","K","paid","approved",10)+item("33333333-0000-0000-0000-0000000000e2",PC,1,10)))
show("T11a أول الشهر",call(CLEAN+inv("33333333-0000-0000-0000-0000000000e4","BOM","paid","approved",10,"date_trunc('month', now())")+item("33333333-0000-0000-0000-0000000000e4",PB,1,10)))
show("T11b معتمد+غير معتمد",call(CLEAN+inv("33333333-0000-0000-0000-0000000000e5","M","paid","approved",10)+item("33333333-0000-0000-0000-0000000000e5",PB,1,10)+inv("33333333-0000-0000-0000-0000000000e6","N","pending","pending",10)+item("33333333-0000-0000-0000-0000000000e6",PB,1,10)))
show("T11c صف شركة ب",call(CLEAN+inv("33333333-0000-0000-0000-0000000000e7","BX","paid","approved",10,"now()",TB)+item("33333333-0000-0000-0000-0000000000e7",PA,1,10,TB)))
