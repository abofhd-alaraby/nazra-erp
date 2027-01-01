/**
 * Fixtures for the v5 invoice screen preview.
 *
 * They exist so the approved screen can be rendered and screenshotted without a
 * database connection (the app's database is frozen for this work). Every value
 * here is invented: no customer, product or amount comes from the live system.
 */
import type {
  InvoiceCustomerOption,
  InvoicePriceListEntry,
  InvoiceProductOption,
  InvoiceSalesRepOption,
  InvoiceWarehouseOption,
} from "@/application/queries/invoiceV5";

export const FIXTURE_CUSTOMERS: InvoiceCustomerOption[] = [
  {
    id: "fixture-customer-1",
    name: "مزرعة النور للدواجن",
    code: "CUS-00024",
    credit_limit: 15000,
    current_balance: 12400,
    price_list_id: "fixture-list-1",
    payment_terms_days: 30,
    preferred_payment_method: "cash",
    phone: null,
  },
  {
    id: "fixture-customer-2",
    name: "شركة الأمانة للتوريدات",
    code: "CUS-00031",
    credit_limit: 50000,
    current_balance: 8200,
    price_list_id: null,
    payment_terms_days: 15,
    preferred_payment_method: "credit",
    phone: null,
  },
];

export const FIXTURE_PRODUCTS: InvoiceProductOption[] = [
  {
    id: "fixture-product-1",
    name: "بطارية 4 فولت",
    sku: "847-AV",
    selling_price: 470,
    unit: "قطعة",
    category_id: null,
  },
  {
    id: "fixture-product-2",
    name: "ملف بادي 25 كجم",
    sku: "FED-ST",
    selling_price: 320,
    unit: "شيكارة",
    category_id: null,
  },
  {
    id: "fixture-product-3",
    name: "زيت محرك 5 لتر",
    sku: "OIL-5L",
    selling_price: 140,
    unit: "جركن",
    category_id: null,
  },
  {
    id: "fixture-product-4",
    name: "بادي تغليف 50 كجم",
    sku: "BAR-50",
    selling_price: 560,
    unit: "شيكارة",
    category_id: null,
  },
];

export const FIXTURE_PRICE_LIST = {
  id: "fixture-list-1",
  name: "قائمة أسعار الجملة",
};

export const FIXTURE_PRICE_LIST_ENTRIES: InvoicePriceListEntry[] = [
  {
    price_list_id: "fixture-list-1",
    product_id: "fixture-product-1",
    price: 450,
    discount_percentage: 0,
    min_quantity: null,
  },
  {
    price_list_id: "fixture-list-1",
    product_id: "fixture-product-2",
    price: 320,
    discount_percentage: 5,
    min_quantity: null,
  },
  {
    price_list_id: "fixture-list-1",
    product_id: "fixture-product-3",
    price: 140,
    discount_percentage: 0,
    min_quantity: null,
  },
];

export const FIXTURE_WAREHOUSES: InvoiceWarehouseOption[] = [
  { id: "fixture-warehouse-1", name: "مخزن 1", is_active: true },
  { id: "fixture-warehouse-2", name: "مخزن 2", is_active: true },
];

export const FIXTURE_SALES_REPS: InvoiceSalesRepOption[] = [
  { id: "fixture-rep-1", full_name: "محمود عبد الله" },
  { id: "fixture-rep-2", full_name: "سارة فؤاد" },
];

export const FIXTURE_STOCK = [
  {
    product_id: "fixture-product-1",
    warehouse_id: "fixture-warehouse-1",
    quantity: 120,
  },
  {
    product_id: "fixture-product-2",
    warehouse_id: "fixture-warehouse-1",
    quantity: 10,
  },
  {
    product_id: "fixture-product-3",
    warehouse_id: "fixture-warehouse-1",
    quantity: 3,
  },
  {
    product_id: "fixture-product-4",
    warehouse_id: "fixture-warehouse-1",
    quantity: 64,
  },
];

export const FIXTURE_NOTE_TEMPLATES = [
  "الدفع عند الاستلام",
  "التقسيط على 3 دفعات",
  "الأسعار سارية 15 يوم",
];
