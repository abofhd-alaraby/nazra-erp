-- TEST SEED — stage 1: master data on the NEW test project only.
-- Every row is marked: names start with "اختبار -" and notes contain TEST-SEED.
do $$
declare
  v_tenant uuid;
  v_cat_house uuid; v_cat_feed uuid; v_cat_water uuid; v_cat_spare uuid;
begin
  select id into v_tenant from tenants order by created_at limit 1;
  if v_tenant is null then raise exception 'no tenant'; end if;

  -- categories
  insert into product_categories (tenant_id, name, description, sort_order)
  values (v_tenant, 'اختبار - عنابر دواجن', 'TEST-SEED', 1)
  on conflict do nothing;
  select id into v_cat_house from product_categories where tenant_id=v_tenant and name='اختبار - عنابر دواجن' limit 1;

  insert into product_categories (tenant_id, name, description, sort_order)
  values (v_tenant, 'اختبار - علافات وسيلوهات', 'TEST-SEED', 2);
  select id into v_cat_feed from product_categories where tenant_id=v_tenant and name='اختبار - علافات وسيلوهات' limit 1;

  insert into product_categories (tenant_id, name, description, sort_order)
  values (v_tenant, 'اختبار - أنظمة مياه', 'TEST-SEED', 3);
  select id into v_cat_water from product_categories where tenant_id=v_tenant and name='اختبار - أنظمة مياه' limit 1;

  insert into product_categories (tenant_id, name, description, sort_order)
  values (v_tenant, 'اختبار - قطع غيار', 'TEST-SEED', 4);
  select id into v_cat_spare from product_categories where tenant_id=v_tenant and name='اختبار - قطع غيار' limit 1;

  -- products
  insert into products (tenant_id, name, sku, category_id, description, cost_price, selling_price, min_stock, is_active)
  values
    (v_tenant,'اختبار - عنبر دواجن 6×30 م',      'TST-HOUSE-630',  v_cat_house,'TEST-SEED عنبر تسمين كامل',      95000,135000,1,true),
    (v_tenant,'اختبار - عنبر دواجن 8×40 م',      'TST-HOUSE-840',  v_cat_house,'TEST-SEED عنبر تسمين كامل',     140000,195000,1,true),
    (v_tenant,'اختبار - علافة سعة 3 طن',         'TST-FEED-3T',    v_cat_feed, 'TEST-SEED علافة معدنية',         8500,12500,2,true),
    (v_tenant,'اختبار - علافة سعة 5 طن',         'TST-FEED-5T',    v_cat_feed, 'TEST-SEED علافة معدنية',        13000,18500,2,true),
    (v_tenant,'اختبار - سيلو علف 10 طن',         'TST-SILO-10T',   v_cat_feed, 'TEST-SEED سيلو مجلفن',           26000,37000,1,true),
    (v_tenant,'اختبار - خط مياه أوتوماتيك 100م', 'TST-WATER-100',  v_cat_water,'TEST-SEED خط شرب أوتوماتيك',     4200,6400,3,true),
    (v_tenant,'اختبار - حلمات شرب (100 قطعة)',   'TST-NIPPLE-100', v_cat_water,'TEST-SEED حلمات نبل',             380,650,10,true),
    (v_tenant,'اختبار - سخان مياه 50 لتر',       'TST-HEATER-50',  v_cat_water,'TEST-SEED سخان دواجن',            1900,2900,2,true),
    (v_tenant,'اختبار - مروحة تهوية 90 سم',      'TST-FAN-90',     v_cat_house,'TEST-SEED مروحة عنبر',            2400,3600,4,true),
    (v_tenant,'اختبار - شفاط هواء 60 سم',        'TST-EXH-60',     v_cat_house,'TEST-SEED شفاط',                  1700,2500,4,true),
    (v_tenant,'اختبار - دفاية تسمين 40 كجم',     'TST-BROOD-40',   v_cat_house,'TEST-SEED دفاية',                 1100,1750,5,true),
    (v_tenant,'اختبار - عداد علف أوتوماتيك',     'TST-METER-FEED', v_cat_feed, 'TEST-SEED عداد',                  900,1400,5,true),
    (v_tenant,'اختبار - حزام ناقل 6 م',          'TST-BELT-6',     v_cat_spare,'TEST-SEED حزام',                  2200,3300,3,true),
    (v_tenant,'اختبار - موتور تهوية 1.5 حصان',   'TST-MOTOR-15',   v_cat_spare,'TEST-SEED موتور',                1650,2450,4,true),
    (v_tenant,'اختبار - بطارية 40 أمبير',        'TST-BAT-40',     v_cat_spare,'TEST-SEED بطارية',               1250,1800,6,true);

  -- customers
  insert into customers (tenant_id, name, customer_type, phone, email, city, governorate, credit_limit, notes, is_active, payment_terms_days)
  values
    (v_tenant,'اختبار - مزرعة النيل للدواجن','farm','01001112233','nile-test@example.com','المنوفية','المنوفية',150000,'TEST-SEED',true,30),
    (v_tenant,'اختبار - مزارع الدلتا الحديثة','farm','01112223344','delta-test@example.com','طنطا','الغربية',200000,'TEST-SEED',true,45),
    (v_tenant,'اختبار - شركة الوفاء للتجهيزات','company','01223334455','wafa-test@example.com','القاهرة','القاهرة',300000,'TEST-SEED',true,30),
    (v_tenant,'اختبار - مزرعة الشرق للبيض','farm','01034445566','sharq-test@example.com','الزقازيق','الشرقية',120000,'TEST-SEED',true,15),
    (v_tenant,'اختبار - أحمد عبد الرحمن','individual','01145556677','ahmed-test@example.com','ملوي','المنيا',50000,'TEST-SEED',true,0),
    (v_tenant,'اختبار - مزرعة الأمل','farm','01256667788','amal-test@example.com','بني سويف','بني سويف',90000,'TEST-SEED',true,30),
    (v_tenant,'اختبار - مؤسسة الصفا الزراعية','company','01067778899','safa-test@example.com','الإسكندرية','الإسكندرية',250000,'TEST-SEED',true,60),
    (v_tenant,'اختبار - مزرعة بركة الدواجن','farm','01178889900','barka-test@example.com','كفر الشيخ','كفر الشيخ',80000,'TEST-SEED',true,30),
    (v_tenant,'اختبار - محمد سيد','individual','01289990011','msayed-test@example.com','أسيوط','أسيوط',40000,'TEST-SEED',true,0),
    (v_tenant,'اختبار - تعاونية المنيا الزراعية','company','01090001122','coop-test@example.com','المنيا','المنيا',180000,'TEST-SEED',true,45);

  -- suppliers
  insert into suppliers (tenant_id, name, contact_person, phone, email, city, governorate, notes, is_active, payment_terms_days)
  values
    (v_tenant,'اختبار - مصنع الحديد والصلب','م. طارق','01011119999','steel-test@example.com','القاهرة','القاهرة','TEST-SEED',true,30),
    (v_tenant,'اختبار - شركة الأعلاف المتحدة','أ. سامي','01222228888','feed-test@example.com','الجيزة','الجيزة','TEST-SEED',true,15),
    (v_tenant,'اختبار - تكنولوجيا المياه','م. هشام','01033337777','water-test@example.com','الإسكندرية','الإسكندرية','TEST-SEED',true,30),
    (v_tenant,'اختبار - قطع غيار الدواجن','أ. رجب','01144446666','spare-test@example.com','المنوفية','المنوفية','TEST-SEED',true,0),
    (v_tenant,'اختبار - الوطنية للبطاريات','أ. عمرو','01255555555','battery-test@example.com','القليوبية','القليوبية','TEST-SEED',true,45);

  -- employees
  insert into employees (tenant_id, employee_number, full_name, phone, job_title, department, hire_date, employment_status, base_salary, notes)
  values
    (v_tenant,'TST-EMP-001','اختبار - خالد فني تركيبات','01012345678','فني تركيبات','التركيبات', current_date - 400, 'active', 7000, 'TEST-SEED'),
    (v_tenant,'TST-EMP-002','اختبار - سعاد محاسبة','01098765432','محاسب','المالية', current_date - 700, 'active', 9000, 'TEST-SEED'),
    (v_tenant,'TST-EMP-003','اختبار - محمود مندوب مبيعات','01122334455','مندوب مبيعات','المبيعات', current_date - 250, 'active', 6000, 'TEST-SEED');

  -- tasks
  insert into tasks (tenant_id, title, description, priority, due_date)
  values
    (v_tenant,'اختبار - تركيب عنبر 6×30','TEST-SEED زيارة مزرعة النيل','high', current_date + 3),
    (v_tenant,'اختبار - متابعة دفعة مورد الأعلاف','TEST-SEED تحصيل','medium', current_date + 7);

  -- الفترة المحاسبية للسنة الحالية: بدونها أي قيد بتاريخ السنة دي بيترفض
  -- (enforce_fiscal_period_open). الفترات اللي بتتفتح تلقائيًا على المستأجر
  -- الجديد هي 2027 و2028، فالـseed على 2026 كان بيفشل عند أول قيد افتتاحي.
  insert into fiscal_periods (tenant_id, name, start_date, end_date, status, is_closed)
  select v_tenant,
         'السنة المالية ' || extract(year from current_date)::int,
         make_date(extract(year from current_date)::int, 1, 1),
         make_date(extract(year from current_date)::int, 12, 31),
         'open', false
   where not exists (
     select 1 from fiscal_periods f
      where f.tenant_id = v_tenant
        and f.start_date <= make_date(extract(year from current_date)::int, 1, 1)
        and f.end_date   >= make_date(extract(year from current_date)::int, 12, 31)
   );

  raise notice 'stage1 done for tenant %', v_tenant;
end $$;
