import 'package:checklist_app/core/services/user_identity_service.dart';
import 'package:checklist_app/core/theme/app_theme.dart';
import 'package:checklist_app/core/utils/quantity.dart';
import 'package:checklist_app/features/shopping_list/data/shopping_repository.dart';
import 'package:checklist_app/features/shopping_list/models/category.dart';
import 'package:checklist_app/features/shopping_list/models/shopping_item.dart';
import 'package:checklist_app/features/shopping_list/screens/shopping_list_screen.dart';
import 'package:checklist_app/features/shopping_list/services/item_suggestions.dart';
import 'package:checklist_app/features/shopping_list/state/shopping_list_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late ShoppingListController controller;

  Future<void> open(
    WidgetTester tester, {
    Future<void> Function()? prepare,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final identity = UserIdentityService();
    await identity.initialize();
    controller = ShoppingListController(
      await ShoppingRepository.create(),
      identity,
    );
    await controller.initialize();
    await prepare?.call();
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
  }

  Future<void> openSheet(WidgetTester tester, {bool last = false}) async {
    final buttons = find.byTooltip('Adicionar item');
    await tester.tap(last ? buttons.last : buttons.first);
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String name) async {
    await tester.enterText(find.byType(TextField).first, name);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  /// Usa os itens em uma compra anterior e abre uma lista nova.
  Future<void> buyBefore() async {
    final market = await controller.addCategory('Mercearia');
    await controller.addItem(
      'Arroz',
      market.id,
      quantityValue: 5,
      quantityUnit: 'kg',
      priceValue: 6,
      priceUnit: 'kg',
      totalValue: 30,
    );
    await controller.addItem('Açúcar', null);
    final list = await controller.addShoppingList('Nova');
    await controller.setActiveList(list.id);
  }

  testWidgets('Cinco itens em sequência, sem fechar nem perder o foco', (
    tester,
  ) async {
    await open(tester);
    await openSheet(tester);
    const names = ['Arroz', 'Feijão', 'Sal', 'Café', 'Leite'];
    for (final name in names) {
      await type(tester, name);
      final field = tester.widget<TextField>(find.byType(TextField).first);
      expect(field.controller!.text, isEmpty);
      expect(field.focusNode!.hasFocus, true);
    }
    expect(find.textContaining('já adicionou 5 itens agora'), findsOneWidget);
    expect(controller.allItems.map((i) => i.name), names);
    expect(controller.allItems.every((i) => i.quantityValue == 1), true);

    await tester.tap(find.text('Concluir'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Adicionar itens'), findsNothing);
  });

  testWidgets('Teclado que devolve o texto não repete nem acusa o item', (
    tester,
  ) async {
    await open(tester);
    await openSheet(tester);
    String text() =>
        tester.widget<TextField>(find.byType(TextField).first).controller!.text;

    await type(tester, 'Arroz');
    // Alguns teclados confirmam a palavra em composição depois do "concluído"
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'Arroz',
        selection: TextSelection.collapsed(offset: 5),
      ),
    );
    await tester.pumpAndSettle();
    expect(text(), isEmpty);
    expect(find.textContaining('Já existe um item'), findsNothing);
    expect(find.text('"Arroz" adicionado'), findsOneWidget);

    // Digitando logo em seguida, só o que é novo fica
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'ArrozF',
        selection: TextSelection.collapsed(offset: 6),
      ),
    );
    await tester.pumpAndSettle();
    expect(text(), 'F');
    await type(tester, 'Feijão');
    expect(controller.allItems.map((i) => i.name), ['Arroz', 'Feijão']);
  });

  testWidgets('Nome vazio não adiciona', (tester) async {
    await open(tester);
    await openSheet(tester);
    await type(tester, '   ');
    expect(controller.allItems, isEmpty);
  });

  testWidgets('Sugestão adiciona sem preço, na categoria de mesmo nome', (
    tester,
  ) async {
    late AddCategoryResult category;
    await open(
      tester,
      prepare: () async {
        await buyBefore();
        category = await controller.addCategory('MERCEARIA');
      },
    );
    await openSheet(tester);
    await tester.tap(find.text('Arroz, 5 kg'));
    await tester.pumpAndSettle();

    final item = controller.allItems.single;
    expect(
      (item.name, item.quantityValue, item.quantityUnit),
      ('Arroz', 5, 'kg'),
    );
    expect((item.priceValue, item.totalValue), (0, 0));
    expect(item.categoryId, category.id);
    expect(find.textContaining('adicionado em MERCEARIA'), findsOneWidget);
    // O que já está na lista deixa de ser sugerido
    expect(find.text('Arroz, 5 kg'), findsNothing);
  });

  testWidgets('Em uma categoria escolhida, a sugestão fica nela', (
    tester,
  ) async {
    late AddCategoryResult chosen;
    await open(
      tester,
      prepare: () async {
        await buyBefore();
        await controller.addCategory('Mercearia');
        chosen = await controller.addCategory('Festa');
      },
    );
    await openSheet(tester, last: true);
    expect(find.text('Festa'), findsNWidgets(2));
    await tester.tap(find.text('Arroz, 5 kg'));
    await tester.pumpAndSettle();
    expect(controller.allItems.single.categoryId, chosen.id);
  });

  testWidgets('Busca ignora acentos e avisa sobre item repetido', (
    tester,
  ) async {
    await open(tester, prepare: buyBefore);
    await openSheet(tester);
    await tester.enterText(find.byType(TextField).first, 'acu');
    await tester.pumpAndSettle();
    expect(find.text('Açúcar'), findsOneWidget);
    expect(find.text('Arroz, 5 kg'), findsNothing);

    await type(tester, 'Açúcar');
    await tester.enterText(find.byType(TextField).first, 'acucar');
    await tester.pumpAndSettle();
    expect(find.textContaining('Já existe um item'), findsOneWidget);
    await type(tester, 'acucar');
    expect(controller.allItems, hasLength(2));
  });

  testWidgets('Mais detalhes: preenche, soma e volta ao padrão', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await open(tester, prepare: buyBefore);
    await openSheet(tester);
    await tester.tap(find.text('Mais detalhes'));
    await tester.pumpAndSettle();

    // Com os detalhes abertos, a sugestão só preenche
    await tester.tap(find.text('Arroz, 5 kg'));
    await tester.pumpAndSettle();
    expect(controller.allItems, isEmpty);
    await tester.enterText(find.byType(TextField).last, '650');
    await tester.pumpAndSettle();
    expect(find.textContaining('32,50'), findsOneWidget);
    await tester.tap(find.text('Adicionar item'));
    await tester.pumpAndSettle();
    expect(controller.allItems.single.totalValue, 32.5);

    await type(tester, 'Sal');
    final salt = controller.allItems.last;
    expect(
      (salt.quantityValue, salt.quantityUnit, salt.priceValue),
      (1, 'und', 0),
    );
  });

  test('Sugestões: mais usados primeiro, com os dados da última vez', () {
    ShoppingItem item(String name, int day, {double quantity = 1}) =>
        ShoppingItem(
          id: '$name$day',
          name: name,
          createdAt: DateTime(2026, 1, day),
          quantityValue: quantity,
          categoryId: day == 3 ? 'c' : null,
        );
    final suggestions = buildItemSuggestions([
      (categories: <Category>[], items: [item('Café', 1), item('Sal', 5)]),
      (
        categories: [Category(id: 'c', name: 'Bebidas')],
        items: [item('café ', 3, quantity: 2)],
      ),
    ]);
    expect(suggestions.map((s) => s.name), ['café', 'Sal']);
    expect(
      (suggestions.first.quantity, suggestions.first.categoryName),
      (2, 'Bebidas'),
    );
  });

  test('Quantidades', () {
    expect(
      [1.0, 1.5, 0.125, 10.0, 100.0, 1500.0, 0.1 + 0.2].map(formatQuantity),
      ['1', '1,5', '0,125', '10', '100', '1500', '0,3'],
    );
    expect(['1,5', '1.5', '2', '0', '', 'x', ','].map(parseQuantity), [
      1.5,
      1.5,
      2,
      null,
      null,
      null,
      null,
    ]);
  });
}
