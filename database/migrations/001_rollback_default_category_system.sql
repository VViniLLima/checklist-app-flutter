-- =====================================================
-- Rollback Script for Default Category System
-- =====================================================

-- =====================================================
-- Remove Triggers
-- =====================================================

-- Drop the default category trigger
DROP TRIGGER IF EXISTS trg_set_default_category ON itens_da_lista;

-- =====================================================
-- Remove Functions
-- =====================================================

-- Drop utility functions
DROP FUNCTION IF EXISTS update_list_sem_categoria(UUID);
DROP FUNCTION IF EXISTS set_default_category_if_null();
DROP FUNCTION IF EXISTS get_or_create_sem_categoria(UUID);

-- =====================================================
-- Remove Tables and Data
-- =====================================================

-- Remove default categories table
DROP TABLE IF EXISTS default_categories;

-- =====================================================
-- Remove Indexes
-- =====================================================

-- Remove performance index
DROP INDEX IF EXISTS idx_categorias_da_lista_lista_nome;

-- =====================================================
-- Verification Queries
-- =====================================================

-- Verify cleanup
SELECT 'Cleanup verification:' as info;
SELECT 
    trigger_name,
    event_object_table as table_name
FROM information_schema.triggers
WHERE trigger_name LIKE '%sem_categoria%';

-- Verify functions are removed
SELECT 'Functions remaining (should be 0):' as info;
SELECT COUNT(*) as count
FROM information_schema.routines
WHERE routine_name LIKE '%sem_categoria%';

-- Verify tables are removed
SELECT 'Tables remaining (should be 0):' as info;
SELECT COUNT(*) as count
FROM information_schema.tables
WHERE table_name = 'default_categories';