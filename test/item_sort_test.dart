import 'package:checklist_app/core/services/user_identity_service.dart';
import 'package:checklist_app/core/theme/app_theme.dart';
import 'package:checklist_app/features/shopping_list/data/shopping_repository.dart';
import 'package:checklist_app/features/shopping_list/models/item_sort.dart';
import 'package:checklist_app/features/shopping_list/models/shopping_list.dart';
import 'package:checklist_app/features/shopping_list/screens/shopping_list_screen.dart';
import 'package:checklist_app/features/shopping_list/state/shopping_list_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late ShoppingListController controller;

  Future<void> openData() async {
    final identity = UserIdentityService();
    await identity.initialize();
    controller = ShoppingListController(
      await ShoppingRepository.create(),
      identity,
    );
    await controller.initialize();
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await openData();
  });

  List<String> names([String? categoryId]) => [
    for (final i in controller.getItemsByCategory(categoryId)) i.name,
  ];
  String idOf(String name) =>
      controller.allItems.firstWhere((i) => i.name == name).id;

  Future<void> add(List<String> items, [String? categoryId]) async {
    for (final name in items) {
      await controller.addItem(name, categoryId);
    }
  }

  test('Cada ordem, com os marcados sempre no fim', () async {
    await add(['Pão', 'água', 'Zinco', 'Ácido', 'Marcado']);
    await controller.toggleItemCheck(idOf('Marcado'));
    const expected = {
      ItemSort.oldest: ['Pão', 'água', 'Zinco', 'Ácido', 'Marcado'],
      ItemSort.newest: ['Ácido', 'Zinco', 'água', 'Pão', 'Marcado'],
      ItemSort.nameAsc: ['Ácido', 'água', 'Pão', 'Zinco', 'Marcado'],
      ItemSort.nameDesc: ['Zinco', 'Pão', 'água', 'Ácido', 'Marcado'],
    };
    for (final MapEntry(key: sort, value: order) in expected.entries) {
      await controller.setItemSort(sort);
      expect(names(), order, reason: sort.label);
    }
    // Manual começa como estava na tela
    await controller.setItemSort(ItemSort.manual);
    expect(names(), expected[ItemSort.nameDesc]);
  });

  test('Manual: reordena, guarda e volta depois de outra ordem', () async {
    await add(['A', 'B', 'C', 'D']);
    await controller.reorderItem(idOf('D'), 0);
    expect(names(), ['A', 'B', 'C', 'D'], reason: 'só vale na ordem manual');

    await controller.setItemSort(ItemSort.manual);
    await controller.reorderItem(idOf('D'), 0);
    await controller.reorderItem(idOf('A'), 2);
    expect(names(), ['D', 'B', 'A', 'C']);
    await add(['E']);
    expect(names().last, 'E');

    await controller.setItemSort(ItemSort.nameAsc);
    await openData(); // reabre o app
    expect(controller.itemSort, ItemSort.nameAsc);
    await controller.setItemSort(ItemSort.manual);
    expect(names(), ['D', 'B', 'A', 'C', 'E']);
  });

  test('Item movido entra no fim da outra categoria', () async {
    final category = await controller.addCategory('Frutas');
    await add(['Sal']);
    await add(['Uva', 'Pera'], category.id);
    await controller.setItemSort(ItemSort.manual);
    await controller.moveItemToCategory(idOf('Sal'), category.id);
    expect(names(category.id), ['Uva', 'Pera', 'Sal']);
  });

  test('A escolha vale só para a lista aberta e acompanha a cópia', () async {
    final first = controller.activeListId!;
    await add(['B', 'A']);
    await controller.setItemSort(ItemSort.nameAsc);
    final other = await controller.addShoppingList('Outra');
    await controller.setActiveList(other.id);
    expect(controller.itemSort, ItemSort.oldest);
    await controller.duplicateShoppingList(first);
    final copy = controller.shoppingLists.last;
    expect(copy.itemSort, ItemSort.nameAsc);
    expect(ShoppingList.fromJson(copy.toJson()), copy);
    expect(ItemSort.fromCode('futura'), ItemSort.oldest);
  });

  testWidgets('Escolher Manual, arrastar pela alça e usar o menu', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await add(['A', 'B', 'C', 'Feito']);
    await controller.toggleItemCheck(idOf('Feito'));
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: controller,
        child: MaterialApp(
          theme: AppTheme.light,
          home: const ShoppingListScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.drag_handle), findsNothing);

    await tester.tap(find.byTooltip('Ordenar itens'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manual'));
    await tester.pumpAndSettle();
    // O item marcado não pode ser arrastado
    final handles = find.byIcon(Icons.drag_handle);
    expect(handles, findsNWidgets(3));

    final gesture = await tester.startGesture(tester.getCenter(handles.first));
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(names(), ['B', 'C', 'A', 'Feito']);
    expect(tester.takeException(), isNull);

    Future<void> menu(int index, String option) async {
      await tester.tap(find.byTooltip('Ações do item').at(index));
      await tester.pumpAndSettle();
      await tester.tap(find.text(option));
      await tester.pumpAndSettle();
    }

    await menu(2, 'Subir');
    expect(names(), ['B', 'A', 'C', 'Feito']);
    await menu(0, 'Descer');
    expect(names(), ['A', 'B', 'C', 'Feito']);

    // Marcar e desmarcar troca o item de grupo sem erro
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    expect(names(), ['B', 'C', 'Feito', 'A']);
    await menu(3, 'Desmarcar');
    expect(names(), ['A', 'B', 'C', 'Feito']);
    expect(tester.takeException(), isNull);
  });
}
