# H16 — تغطية السجل: الـ٢١ إشعار دائن القدامى

**التاريخ:** ٢٨ ديسمبر ٢٠٢٦ · **الحزمة:** `20261228184500_h16_credit_note_posting_log` · `md5(prosrc)=49fa662b1a82e95503c0c3d3ddbb5549`

## ليه الملف ده

حزمة H16 بتضيف سطر لـ`document_posting_log` كل مرة `create_journal_for_credit_note` تعمل قيد. **الدالة بتتخطى الإشعار لو القيد بتاعه موجود بالفعل** (`journal_exists`), فالإشعارات الـ٢١ اللي اتقيّدت قبل الحزمة **مش هيتكتب لها سطر** — ولأي مدقق بعد سنة ده هيبان كأن السجل ناقص.

**الرقم اللي بيتحقق:** `select count(*) from document_posting_log where document_type='credit_note'` = **٠** بعد التنفيذ، و**هيفضل ٠** لحد أول إشعار جديد يتقيّد بعد الحزمة.

## الـ٢١ إشعار — قيدهم موجود قبل الحزمة

| # | credit_note_id | الرقم | الحالة | التاريخ | journal_id |
|---|---|---|---|---|---|
| 1 | `77797c46-e017-45e1-b4e3-1ecf1aad3482` | CN-2026-00001 | confirmed | 2026-07-08 | `fe6eca9f-ff0f-42ad-b3af-f8be7d2adcb1` |
| 2 | `2156deaf-9223-46eb-ba45-f4de5fc7c397` | CN-2026-00001 | confirmed | 2026-07-12 | `84e322b5-0b56-4721-82a6-9ad7725e1833` |
| 3 | `570cdc11-0e9b-4fe3-9a8b-286b151e63d1` | CN-2026-00002 | confirmed | 2026-07-14 | `74e12a81-d57c-48c7-a3f4-f6bb6a1475a0` |
| 4 | `152538b1-ec01-4ef1-9391-2433bbafb0d0` | CN-2026-00002 | confirmed | 2026-08-10 | `3bdedfc7-e46b-4939-b9bb-2fd1077f9c25` |
| 5 | `a79964e5-c4ca-46ec-a3d2-d0e0eedb5d80` | CN-2026-00003 | confirmed | 2026-08-13 | `e124ae96-6e71-4b04-97ee-75f4e52bc1e9` |
| 6 | `8d2c1817-3e22-4a88-8f69-1b094d1fb82b` | CN-2026-00003 | confirmed | 2026-08-14 | `18e4bbe5-16e8-4251-b9bd-59885191dc92` |
| 7 | `ed96d711-a505-497c-abba-e0ad37da68e9` | CN-2026-00004 | confirmed | 2026-08-17 | `79b37ee7-8965-48e9-a923-d8d0997b2aa5` |
| 8 | `4484c86d-d353-47cc-ad43-8888de938c82` | CN-2026-00004 | confirmed | 2026-09-08 | `f503d433-89c4-4a84-b486-58be780e9aa1` |
| 9 | `c42651b2-08a4-4838-b56c-d6b29f40170a` | CN-2026-00005 | confirmed | 2026-09-09 | `1cb8c7f6-34dc-4355-867f-d5076392cc19` |
| 10 | `05c42126-8684-4c0d-80da-193dda809b35` | CN-2026-00005 | confirmed | 2026-09-11 | `d52118ad-1881-40a8-8d75-53939f74fc21` |
| 11 | `d9eaee23-4e31-4ffc-87e7-8e6ac554202d` | CN-2026-00006 | confirmed | 2026-09-11 | `26050539-c12a-40ae-bcd6-4f527acaa0fb` |
| 12 | `e9244c4c-a094-46e1-9750-1d094d44f632` | CN-2026-00006 | confirmed | 2026-10-09 | `756c216f-0d50-42c5-ad4e-7ba3ce26c1c5` |
| 13 | `723528cb-596a-4749-bf0e-35801f787e8d` | CN-2026-00007 | confirmed | 2026-10-17 | `1a924ee4-ac4d-43dd-a95e-713d8072c326` |
| 14 | `9dfe1818-ecdb-4265-a912-8a718a30a198` | CN-2026-00007 | confirmed | 2026-10-19 | `a9baacbc-48fa-440a-bc29-e270f110abd3` |
| 15 | `6088670c-9e9a-4dee-b6c7-90db833b8717` | CN-2026-00008 | confirmed | 2026-11-10 | `b55aff9a-fd25-4686-9da1-5cf40fdd7208` |
| 16 | `837c38b2-f946-4b59-a036-b874aa42339a` | CN-2026-00008 | confirmed | 2026-11-11 | `8657606e-09fe-4223-99c5-71e055940c84` |
| 17 | `85b97160-a054-45aa-b645-81a0df48eded` | CN-2026-00009 | confirmed | 2026-11-13 | `c5f1c84c-3095-49b1-a8cc-e456a75a6388` |
| 18 | `9c71032d-855f-4644-ae11-a6733f729811` | CN-2026-00009 | confirmed | 2026-12-08 | `e254f607-7eb3-4f5a-ace0-e5fcf77d6cdd` |
| 19 | `e4cca7f5-f899-4047-a7f8-16e92ef6ce2c` | CN-2026-00010 | confirmed | 2026-12-14 | `4d635cef-a27f-4c5e-96e2-f2c23c6e21a4` |
| 20 | `13f4b3ef-18e7-4ac6-afe2-ef7413262e78` | CN-2026-00010 | confirmed | 2026-12-14 | `35b9f254-478f-42af-bfb5-fb534860a3bd` |
| 21 | `4fb1c738-233b-4f26-8b95-3d5e6a882c18` | CN-2026-00011 | confirmed | 2026-12-15 | `2df890f1-f66e-47d5-9c31-8e02373c56aa` |

## التحقق

```sql
-- كل إشعار منهم له قيد واحد بالظبط:
select count(*) from journals where source_type='credit_note';  -- 21
select count(*) from credit_notes;                               -- 21
select count(*) from document_posting_log where document_type='credit_note';  -- 0
```

**الخلاصة:** التغطية كاملة — كل إشعار دائن في القاعدة له قيده، وصفر إشعار بلا قيد، وصفر سطر في السجل لأن الحزمة لسه ما شافتش إشعار جديد.
