BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT no_plan();
INSERT INTO auth.users(id,email) VALUES ('32000000-0000-0000-0000-000000000001','delete@example.test');
SELECT set_config('request.jwt.claims','{"sub":"32000000-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"glowly_curator":true}}',true);
INSERT INTO brands(id,name) VALUES
  ('32000000-0000-0000-0000-000000000010','Delete Brand'),
  ('32000000-0000-0000-0000-000000000011','Empty Brand');
INSERT INTO ingredients(id,inci_name) VALUES
  ('32000000-0000-0000-0000-000000000020','Delete Free'),
  ('32000000-0000-0000-0000-000000000021','Delete Used'),
  ('32000000-0000-0000-0000-000000000022','Delete Target'),
  ('32000000-0000-0000-0000-000000000023','Delete Source');
UPDATE ingredients SET merged_into_id='32000000-0000-0000-0000-000000000022' WHERE id='32000000-0000-0000-0000-000000000023';
INSERT INTO ingredient_aliases(ingredient_id,alias,alias_normalized) VALUES ('32000000-0000-0000-0000-000000000020','Free alias','free alias');
INSERT INTO products(id,brand_id,name) VALUES ('32000000-0000-0000-0000-000000000030','32000000-0000-0000-0000-000000000010','Delete Cream');
INSERT INTO product_formulas(id,product_id,version,is_current,approved_at) VALUES ('32000000-0000-0000-0000-000000000031','32000000-0000-0000-0000-000000000030',1,true,now());
INSERT INTO product_ingredients(formula_id,position,raw_text,ingredient_id) VALUES ('32000000-0000-0000-0000-000000000031',0,'Delete Used','32000000-0000-0000-0000-000000000021');
INSERT INTO submissions(id,brand_name,product_name,raw_ingredient_text,fingerprint,status,product_id) VALUES ('32000000-0000-0000-0000-000000000040','Delete Brand','Delete Cream','Delete Used','delete-fingerprint','approved','32000000-0000-0000-0000-000000000030');
INSERT INTO submission_tokens(submission_id,position,raw_text,normalized,ingredient_id,resolution) VALUES ('32000000-0000-0000-0000-000000000040',0,'Delete Free','delete free','32000000-0000-0000-0000-000000000020','matched');

SELECT throws_ok($$SELECT delete_ingredient('32000000-0000-0000-0000-000000000021','used')$$,'P0001','ingredient is used in 1 product formula line(s); unlink it or use Merge into instead','used ingredient delete blocked');
SELECT throws_ok($$SELECT delete_ingredient('32000000-0000-0000-0000-000000000022','target')$$,'P0001','ingredient is the merge target of 1 ingredient(s); use Merge into instead','merge target delete blocked');
SELECT throws_ok($$SELECT delete_brand('32000000-0000-0000-0000-000000000010','has products')$$,'P0001','brand still has 1 product(s); delete or move those products first','brand with products delete blocked');
SELECT throws_ok($$SELECT delete_product('32000000-0000-0000-0000-000000000030',' ')$$,'P0001','delete reason required','blank delete reason rejected');

SELECT delete_ingredient('32000000-0000-0000-0000-000000000020','duplicate junk');
SELECT ok(NOT EXISTS(SELECT 1 FROM ingredients WHERE id='32000000-0000-0000-0000-000000000020'),'free ingredient deleted');
SELECT ok(NOT EXISTS(SELECT 1 FROM ingredient_aliases WHERE ingredient_id='32000000-0000-0000-0000-000000000020'),'ingredient children deleted');
SELECT ok((SELECT ingredient_id IS NULL AND resolution='pending' FROM submission_tokens WHERE submission_id='32000000-0000-0000-0000-000000000040'),'submission token link reset to pending');
SELECT ok(EXISTS(SELECT 1 FROM audit_log WHERE entity_type='ingredient' AND entity_id='32000000-0000-0000-0000-000000000020' AND action='delete' AND reason='duplicate junk' AND "before"->'ingredient'->>'inci_name'='Delete Free' AND jsonb_array_length("before"->'aliases')=1),'ingredient delete audit snapshot');

SELECT delete_product('32000000-0000-0000-0000-000000000030','wrong product');
SELECT ok(NOT EXISTS(SELECT 1 FROM products WHERE id='32000000-0000-0000-0000-000000000030'),'product deleted');
SELECT ok(NOT EXISTS(SELECT 1 FROM product_formulas WHERE id='32000000-0000-0000-0000-000000000031'),'product formulas deleted');
SELECT ok(NOT EXISTS(SELECT 1 FROM product_ingredients WHERE formula_id='32000000-0000-0000-0000-000000000031'),'formula ingredients deleted');
SELECT ok((SELECT product_id IS NULL FROM submissions WHERE id='32000000-0000-0000-0000-000000000040'),'submission product link cleared');
SELECT ok(EXISTS(SELECT 1 FROM audit_log WHERE entity_type='product' AND entity_id='32000000-0000-0000-0000-000000000030' AND action='delete' AND jsonb_array_length("before"->'formulas')=1 AND jsonb_array_length("before"->'formula_ingredients')=1),'product delete audit snapshot');

SELECT delete_brand('32000000-0000-0000-0000-000000000010','unused brand');
SELECT ok(NOT EXISTS(SELECT 1 FROM brands WHERE id='32000000-0000-0000-0000-000000000010'),'brand deleted after products removed');
SELECT delete_brand('32000000-0000-0000-0000-000000000011','empty brand');
SELECT ok(NOT EXISTS(SELECT 1 FROM brands WHERE id='32000000-0000-0000-0000-000000000011'),'empty brand deleted');
SELECT ok(EXISTS(SELECT 1 FROM audit_log WHERE entity_type='brand' AND entity_id='32000000-0000-0000-0000-000000000011' AND action='delete' AND "before"->>'name'='Empty Brand'),'brand delete audit snapshot');

SELECT throws_ok($$SELECT undo_audit_log_entry((SELECT id FROM audit_log WHERE entity_type='brand' AND entity_id='32000000-0000-0000-0000-000000000011' AND action='delete'))$$,'P0001','action delete is not auto-reversible','brand delete is not auto-reversible');
SELECT throws_ok($$SELECT undo_audit_log_entry((SELECT id FROM audit_log WHERE entity_type='product' AND entity_id='32000000-0000-0000-0000-000000000030' AND action='delete'))$$,'P0001','action delete is not auto-reversible','product delete is not auto-reversible');
SELECT throws_ok($$SELECT undo_audit_log_entry((SELECT id FROM audit_log WHERE entity_type='ingredient' AND entity_id='32000000-0000-0000-0000-000000000020' AND action='delete'))$$,'P0001','action delete is not auto-reversible','ingredient delete is not auto-reversible');

SELECT set_config('request.jwt.claims','{"sub":"32000000-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{}}',true);
SELECT throws_ok($$SELECT delete_product(NULL::uuid, NULL::text)$$,'42501','curator authentication required','delete_product rejects non-curators');
SELECT throws_ok($$SELECT delete_ingredient(NULL::uuid, NULL::text)$$,'42501','curator authentication required','delete_ingredient rejects non-curators');
SELECT throws_ok($$SELECT delete_brand(NULL::uuid, NULL::text)$$,'42501','curator authentication required','delete_brand rejects non-curators');
SELECT * FROM finish();
ROLLBACK;
