-- =====================================================
-- Database-Level Default Category Implementation
-- Solution 4: PostgreSQL Functions and Triggers
-- =====================================================

-- =====================================================
-- Phase 1: Database Schema Modifications
-- =====================================================

-- 1.1 Create Default Categories Table
-- This table stores system-wide default category templates
CREATE TABLE IF NOT EXISTS default_categories (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL UNIQUE,
    cor_hex TEXT NOT NULL DEFAULT '#E3F2FD',
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- Insert the default 'Sem categoria' category template
INSERT INTO default_categories (name, cor_hex) 
VALUES ('Sem categoria', '#E3F2FD')
ON CONFLICT (name) DO NOTHING;

-- 1.2 Create Function to Get or Create Sem Categoria
-- This function ensures each list has a sem-categoria category
CREATE OR REPLACE FUNCTION get_or_create_sem_categoria(list_uuid UUID)
RETURNS UUID AS $$
DECLARE
    default_cat_id UUID;
    list_cat_id UUID;
    cat_count INTEGER;
BEGIN
    -- Get the default category ID from the template
    SELECT id INTO default_cat_id FROM default_categories WHERE name = 'Sem categoria';
    
    -- Check if sem-categoria already exists for this list
    SELECT COUNT(*) INTO cat_count 
    FROM categorias_da_lista 
    WHERE lista_id = list_uuid AND nome = 'Sem categoria';
    
    -- If not found, create it using the default category properties
    IF cat_count = 0 THEN
        -- Insert the sem-categoria category for this specific list
        INSERT INTO categorias_da_lista (
            lista_id, 
            nome, 
            cor_hex, 
            ordem, 
            colapsada, 
            criado_em, 
            atualizado_em
        )
        VALUES (
            list_uuid, 
            'Sem categoria', 
            '#E3F2FD', 
            0, 
            false, 
            NOW(), 
            NOW()
        )
        RETURNING id INTO list_cat_id;
    ELSE
        -- Get the existing sem-categoria ID for this list
        SELECT id INTO list_cat_id 
        FROM categorias_da_lista 
        WHERE lista_id = list_uuid AND nome = 'Sem categoria';
    END IF;
    
    RETURN list_cat_id;
END;
$$ LANGUAGE plpgsql;

-- 1.3 Create Trigger Function for Default Category Assignment
-- This function automatically assigns sem-categoria if categoryId is null
CREATE OR REPLACE FUNCTION set_default_category_if_null()
RETURNS TRIGGER AS $$
BEGIN
    -- If categoria_id is NULL, automatically assign the sem-categoria category
    IF NEW.categoria_id IS NULL THEN
        NEW.categoria_id := get_or_create_sem_categoria(NEW.lista_id);
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- 1.4 Create and Apply Trigger
-- This trigger fires before insert on itens_da_lista
DROP TRIGGER IF EXISTS trg_set_default_category ON itens_da_lista;

CREATE TRIGGER trg_set_default_category
    BEFORE INSERT ON itens_da_lista
    FOR EACH ROW
    EXECUTE FUNCTION set_default_category_if_null();

-- 1.5 Create Function for Updating Default Category
-- Utility function to ensure sem-categoria exists for a list
CREATE OR REPLACE FUNCTION update_list_sem_categoria(list_uuid UUID)
RETURNS VOID AS $$
BEGIN
    -- Ensure the sem-categoria category exists for the list
    PERFORM get_or_create_sem_categoria(list_uuid);
END;
$$ LANGUAGE plpgsql;

-- 1.6 Create Index for Performance
-- Add index on lista_id and nome for faster sem-categoria lookups
CREATE INDEX IF NOT EXISTS idx_categorias_da_lista_lista_nome 
ON categorias_da_lista(lista_id, nome);

-- =====================================================
-- Verification Queries
-- =====================================================

-- Verify default categories table
SELECT 'Default Categories:' as info;
SELECT * FROM default_categories;

-- Verify the function was created
SELECT 'Functions created:' as info;
SELECT 
    routine_name as function_name,
    routine_type as type
FROM information_schema.routines
WHERE routine_name IN (
    'get_or_create_sem_categoria', 
    'set_default_category_if_null',
    'update_list_sem_categoria'
);

-- Verify the trigger was created
SELECT 'Triggers created:' as info;
SELECT 
    trigger_name,
    event_manipulation as event,
    event_object_table as table_name
FROM information_schema.triggers
WHERE trigger_name = 'trg_set_default_category';

-- =====================================================
-- Data Migration (if needed for existing items)
-- =====================================================

-- Migrate existing items with null categoria_id
DO $$
DECLARE
    list_record RECORD;
BEGIN
    FOR list_record IN SELECT DISTINCT lista_id FROM itens_da_lista LOOP
        -- Get or create sem-categoria for each list
        PERFORM get_or_create_sem_categoria(list_record.lista_id);
    END LOOP;
END $$;

-- Verify no items have null categoria_id after migration
SELECT 'Items without category (should be 0):' as info;
SELECT COUNT(*) as count
FROM itens_da_lista
WHERE categoria_id IS NULL;

-- =====================================================
-- Test the Function
-- =====================================================

-- Test: Create a test item with null categoria_id
-- (Uncomment to test in development environment)
-- 
-- INSERT INTO itens_da_lista (
--     lista_id,
--     categoria_id,
--     nome,
--     quantidade_compra,
--     unidade_compra,
--     preco_base_centavos,
--     unidade_preco,
--     valor_total_centavos,
--     completo,
--     origem,
--     ordem,
--     criado_em,
--     atualizado_em,
--     removido_em
-- )
-- VALUES (
--     (SELECT id FROM listas_do_usuario LIMIT 1),
--     NULL,  -- This should trigger automatic sem-categoria assignment
--     'Test Item',
--     1.0,
--     'und',
--     100,
--     'und',
--     100,
--     false,
--     'manual',
--     0,
--     NOW(),
--     NOW(),
--     NULL
-- );

-- -- Check if the item was assigned a categoria_id
-- SELECT 
--     i.id as item_id,
--     i.nome as item_name,
--     i.categoria_id,
--     c.nome as category_name
-- FROM itens_da_lista i
-- LEFT JOIN categorias_da_lista c ON i.categoria_id = c.id
-- WHERE i.nome = 'Test Item';