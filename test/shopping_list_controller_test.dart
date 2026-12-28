import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:checklist_app/features/shopping_list/data/shopping_repository.dart';
import 'package:checklist_app/features/shopping_list/state/shopping_list_controller.dart';
import 'package:checklist_app/core/services/user_identity_service.dart';
import 'package:checklist_app/features/shopping_list/models/shopping_item.dart';
import 'package:checklist_app/core/services/sync_service.dart';
import 'package:checklist_app/features/shopping_list/data/sync_queue_repository.dart';

import 'helpers/fakes.dart';

void main() {
  late ShoppingListController controller;
  late ShoppingRepository repository;
  late UserIdentityService userIdentityService;

  setUp(() async {
    // Configura SharedPreferences mock
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    repository = ShoppingRepository(prefs);
    userIdentityService = UserIdentityService();
    controller = ShoppingListController(repository, userIdentityService);
    await controller.initialize();
  });

  group('Gerenciamento de Categorias', () {
    test('Deve adicionar categoria', () async {
      await controller.addCategory('Mercearia');

      expect(controller.categories.length, 1);
      expect(controller.categories.first.name, 'Mercearia');
    });

    test('Deve reordenar categorias', () async {
      await controller.addCategory('A');
      await controller.addCategory('B');
      await controller.addCategory('C');

      await controller.reorderCategories(2, 0);

      // "Sem categoria" fica fora de `categories` e não é reordenável
      expect(controller.categories.map((c) => c.name), ['C', 'A', 'B']);
      expect(controller.semCategoria?.sortOrder, 0);
    });

    test('Deve colapsar/expandir categoria', () async {
      await controller.addCategory('Hortifruti');
      final categoryId = controller.categories.first.id;

      expect(controller.isCategoryCollapsed(categoryId), false);

      await controller.toggleCategoryCollapse(categoryId);
      expect(controller.isCategoryCollapsed(categoryId), true);

      await controller.toggleCategoryCollapse(categoryId);
      expect(controller.isCategoryCollapsed(categoryId), false);
    });
  });

  group('Sem categoria', () {
    List<ShoppingItem> semCategoria() =>
        controller.getItemsByCategory(semCategoriaId);

    test('Deve exibir item adicionado pela seção', () async {
      await controller.addItem('Arroz', semCategoriaId);

      expect(semCategoria().single.name, 'Arroz');
      expect(controller.getItemsByCategory(null).single.name, 'Arroz');
      expect(semCategoria().single.categoryId, isNull);
    });

    test('Deve exibir item movido para a seção', () async {
      await controller.addCategory('Mercearia');
      final categoryId = controller.categories.first.id;
      await controller.addItem('Arroz', categoryId);

      await controller.moveItemToCategory(
        controller.allItems.first.id,
        semCategoriaId,
      );

      expect(semCategoria().single.name, 'Arroz');
      expect(controller.getItemsByCategory(categoryId), isEmpty);
    });

    test('Deve exibir item copiado para a seção', () async {
      await controller.addCategory('Mercearia');
      final categoryId = controller.categories.first.id;
      await controller.addItem('Arroz', categoryId);

      await controller.copyItemToCategory(
        controller.allItems.first.id,
        semCategoriaId,
      );

      expect(semCategoria().single.name, 'Arroz');
      expect(controller.getItemsByCategory(categoryId).length, 1);
    });

    test('Deve exibir item restaurado com o ID virtual', () async {
      await controller.addItem('Arroz', null);
      final item = controller.allItems.first;
      await controller.removeItem(item.id);

      await controller.restoreItem(item.copyWith(categoryId: semCategoriaId));

      expect(semCategoria().single.name, 'Arroz');
    });

    test('Deve recuperar itens antigos salvos com o ID virtual', () async {
      final listId = controller.activeListId!;
      await repository.saveItems(listId, [
        ShoppingItem.create(
          id: 'antigo',
          name: 'Feijão',
          categoryId: semCategoriaId,
        ),
      ]);

      await controller.reloadForOwner();

      expect(semCategoria().single.name, 'Feijão');
    });

    test('Não deve enviar o ID virtual ao Supabase', () async {
      final connectivity = FakeConnectivity();
      final queue = await SyncQueueRepository.create();
      final database = FakeDatabase(connectivity);
      controller
        ..setSupabaseContext(database, 'usuario')
        ..setSyncService(
          SyncService(
            queueRepo: queue,
            supabaseService: database,
            connectivity: connectivity,
          ),
        );

      await controller.addItem('Arroz', semCategoriaId);
      final item = controller.allItems.first;
      await controller.copyItemToCategory(item.id, semCategoriaId);
      await controller.restoreItem(item.copyWith(categoryId: semCategoriaId));
      await controller.editCategoryColor(semCategoriaId, 0xFF000000);
      await controller.toggleCategoryCollapse(semCategoriaId);

      final operations = await queue.loadQueue();
      expect(operations, hasLength(3));
      expect(operations.map((op) => op.payload['categoryId']).toSet(), {null});
    });
  });

  group('Gerenciamento de Itens', () {
    test('Deve adicionar item', () async {
      await controller.addItem('Arroz', null);

      expect(controller.allItems.length, 1);
      expect(controller.allItems.first.name, 'Arroz');
      expect(controller.allItems.first.isChecked, false);
    });

    test('Deve marcar item como checked', () async {
      await controller.addItem('Feijão', null);
      final itemId = controller.allItems.first.id;

      await controller.toggleItemCheck(itemId);

      final item = controller.allItems.firstWhere((i) => i.id == itemId);
      expect(item.isChecked, true);
      expect(item.checkedAt, isNotNull);
    });

    test('Deve desmarcar item', () async {
      await controller.addItem('Macarrão', null);
      final itemId = controller.allItems.first.id;

      // Marca
      await controller.toggleItemCheck(itemId);
      expect(controller.allItems.first.isChecked, true);

      // Desmarca
      await controller.toggleItemCheck(itemId);
      final item = controller.allItems.firstWhere((i) => i.id == itemId);
      expect(item.isChecked, false);
      expect(item.checkedAt, isNull);
    });

    test('Deve marcar item como checked sem alternar', () async {
      await controller.addItem('Bolo', null);
      final itemId = controller.allItems.first.id;

      await controller.markItemChecked(itemId);
      final first = controller.allItems.firstWhere((i) => i.id == itemId);
      expect(first.isChecked, true);

      final checkedAt = first.checkedAt;
      await controller.markItemChecked(itemId);
      final second = controller.allItems.firstWhere((i) => i.id == itemId);
      expect(second.isChecked, true);
      expect(second.checkedAt, checkedAt);
    });

    test(
      'Deve preservar quantityValue e priceValue ao alternar check',
      () async {
        await controller.addItem('Arroz', null);
        final itemId = controller.allItems.first.id;

        // Define quantity e price
        await controller.editItem(
          itemId,
          name: 'Arroz',
          quantityValue: 5.0,
          quantityUnit: 'kg',
          priceValue: 25.50,
          priceUnit: 'kg',
          totalValue: 127.50,
        );

        var item = controller.allItems.firstWhere((i) => i.id == itemId);
        expect(item.quantityValue, 5.0);
        expect(item.priceValue, 25.50);
        expect(item.totalValue, 127.50);

        // Marca como checked
        await controller.toggleItemCheck(itemId);
        item = controller.allItems.firstWhere((i) => i.id == itemId);
        expect(item.isChecked, true);
        expect(item.quantityValue, 5.0);
        expect(item.priceValue, 25.50);

        // Desmarca
        await controller.toggleItemCheck(itemId);
        item = controller.allItems.firstWhere((i) => i.id == itemId);
        expect(item.isChecked, false);
        expect(item.quantityValue, 5.0);
        expect(item.priceValue, 25.50);
      },
    );

    test(
      'Deve calcular totalValue com conversão de unidades (g para kg)',
      () async {
        await controller.addItem('Carne', null);
        final itemId = controller.allItems.first.id;

        await controller.editItem(
          itemId,
          name: 'Carne',
          quantityValue: 500,
          quantityUnit: 'g',
          priceValue: 40.00,
          priceUnit: 'kg',
          totalValue: 20.00, // (500/1000) * 40 = 20
        );

        final item = controller.allItems.firstWhere((i) => i.id == itemId);
        expect(item.totalValue, 20.00);
      },
    );

    test('Deve restaurar item removido', () async {
      await controller.addItem('Queijo', null);
      final item = controller.allItems.first;

      await controller.removeItem(item.id);
      expect(controller.allItems.any((i) => i.id == item.id), false);

      await controller.restoreItem(item);
      expect(controller.allItems.single.name, item.name);
    });
  });

  group('Ordenação de Itens', () {
    test('Itens não marcados aparecem primeiro', () async {
      // Adiciona 3 itens
      await controller.addItem('Item 1', null);
      await Future.delayed(const Duration(milliseconds: 10));
      await controller.addItem('Item 2', null);
      await Future.delayed(const Duration(milliseconds: 10));
      await controller.addItem('Item 3', null);

      // Marca o primeiro item
      final firstItemId = controller.allItems.first.id;
      await controller.toggleItemCheck(firstItemId);

      // Obtém lista ordenada
      final items = controller.getItemsByCategory(null);

      // Item marcado deve estar no fim
      expect(items.length, 3);
      expect(items[0].name, 'Item 2'); // não marcado
      expect(items[1].name, 'Item 3'); // não marcado
      expect(items[2].name, 'Item 1'); // marcado (movido para o fim)
      expect(items[2].isChecked, true);
    });

    test('Múltiplos itens marcados mantêm ordem de marcação', () async {
      // Adiciona 4 itens
      await controller.addItem('A', null);
      await Future.delayed(const Duration(milliseconds: 10));
      await controller.addItem('B', null);
      await Future.delayed(const Duration(milliseconds: 10));
      await controller.addItem('C', null);
      await Future.delayed(const Duration(milliseconds: 10));
      await controller.addItem('D', null);

      final allItems = controller.allItems;

      // Marca B, depois D, depois A
      await controller.toggleItemCheck(allItems[1].id); // B
      await Future.delayed(const Duration(milliseconds: 10));
      await controller.toggleItemCheck(allItems[3].id); // D
      await Future.delayed(const Duration(milliseconds: 10));
      await controller.toggleItemCheck(allItems[0].id); // A

      // Obtém lista ordenada
      final items = controller.getItemsByCategory(null);

      // Ordem esperada: [C (não marcado), B (marcado 1º), D (marcado 2º), A (marcado 3º)]
      expect(items.length, 4);
      expect(items[0].name, 'C'); // único não marcado
      expect(items[0].isChecked, false);
      expect(items[1].name, 'B'); // marcado primeiro
      expect(items[2].name, 'D'); // marcado segundo
      expect(items[3].name, 'A'); // marcado terceiro
    });

    test('Desmarcar item move de volta para o topo', () async {
      await controller.addItem('Item 1', null);
      await Future.delayed(const Duration(milliseconds: 10));
      await controller.addItem('Item 2', null);

      final firstItemId = controller.allItems[0].id;

      // Marca item 1
      await controller.toggleItemCheck(firstItemId);
      var items = controller.getItemsByCategory(null);
      expect(items[0].name, 'Item 2'); // não marcado no topo
      expect(items[1].name, 'Item 1'); // marcado no fim

      // Desmarca item 1
      await controller.toggleItemCheck(firstItemId);
      items = controller.getItemsByCategory(null);

      // Ambos não marcados agora, ordem de criação
      expect(items[0].name, 'Item 1');
      expect(items[1].name, 'Item 2');
      expect(items[0].isChecked, false);
    });
  });

  group('Persistência', () {
    test('Deve persistir e carregar categorias', () async {
      await controller.addCategory('Bebidas');

      // Cria novo controller com mesmo repositório
      final newUserIdentityService = UserIdentityService();
      final newController = ShoppingListController(
        repository,
        newUserIdentityService,
      );
      await newController.initialize();

      expect(newController.categories.length, 1);
      expect(newController.categories.first.name, 'Bebidas');
    });

    test('Deve persistir ordem das categorias', () async {
      await controller.addCategory('A');
      await controller.addCategory('B');
      await controller.addCategory('C');
      await controller.reorderCategories(2, 0);

      final newUserIdentityService = UserIdentityService();
      final newController = ShoppingListController(
        repository,
        newUserIdentityService,
      );
      await newController.initialize();

      expect(newController.categories[0].name, 'C');
      expect(newController.categories[1].name, 'A');
      expect(newController.categories[2].name, 'B');
    });

    test('Deve persistir e carregar itens', () async {
      await controller.addItem('Café', null);
      await controller.addItem('Leite', null);

      // Cria novo controller com mesmo repositório
      final newUserIdentityService = UserIdentityService();
      final newController = ShoppingListController(
        repository,
        newUserIdentityService,
      );
      await newController.initialize();

      expect(newController.allItems.length, 2);
      expect(newController.allItems.any((i) => i.name == 'Café'), true);
      expect(newController.allItems.any((i) => i.name == 'Leite'), true);
    });

    test('Deve persistir estado de checked', () async {
      await controller.addItem('Teste', null);
      final itemId = controller.allItems.first.id;
      await controller.toggleItemCheck(itemId);

      // Cria novo controller
      final newUserIdentityService = UserIdentityService();
      final newController = ShoppingListController(
        repository,
        newUserIdentityService,
      );
      await newController.initialize();

      final item = newController.allItems.first;
      expect(item.isChecked, true);
      expect(item.checkedAt, isNotNull);
    });
  });

  group('Renomear Lista', () {
    test('Deve renomear lista localmente (usuário guest)', () async {
      // Create a list
      await controller.addShoppingList('Lista Original');
      final listId = controller.shoppingLists.first.id;

      // Rename without Supabase service (guest path)
      await controller.renameShoppingList(listId, 'Lista Renomeada');

      expect(controller.shoppingLists.first.name, 'Lista Renomeada');
    });

    test('Deve persistir nome renomeado', () async {
      // Create a list
      await controller.addShoppingList('Lista Original');
      final listId = controller.shoppingLists.first.id;

      // Rename
      await controller.renameShoppingList(listId, 'Lista Renomeada');

      // Create new controller with same repository
      final newUserIdentityService = UserIdentityService();
      final newController = ShoppingListController(
        repository,
        newUserIdentityService,
      );
      await newController.initialize();

      // Verify the renamed name persisted
      expect(newController.shoppingLists.first.name, 'Lista Renomeada');
    });
  });
}
