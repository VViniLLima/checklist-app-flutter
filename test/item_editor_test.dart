import 'package:checklist_app/core/services/user_identity_service.dart';
import 'package:checklist_app/core/theme/app_theme.dart';
import 'package:checklist_app/features/shopping_list/data/shopping_repository.dart';
import 'package:checklist_app/features/shopping_list/screens/shopping_list_screen.dart';
import 'package:checklist_app/features/shopping_list/state/shopping_list_controller.dart';
import 'package:checklist_app/features/shopping_list/widgets/quantity_stepper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late ShoppingListController controller;

  Future<void> openScreen(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final identity = UserIdentityService();
    await identity.initialize();
    controller = ShoppingListController(
      await ShoppingRepository.create(),
      identity,
    );
    await controller.initialize();
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: controller,
        child: MaterialApp(
          theme: AppTheme.light,
          builder: (context, child) => AnimatedTheme(
            data: AppTheme.light,
            duration: const Duration(milliseconds: 300),
            child: child!,
          ),
          home: const ShoppingListScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Editar item fecha o editor sem erro', (tester) async {
    await openScreen(tester);
    await controller.addItem('Arroz', null);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Arroz'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Feijão');
    await tester.ensureVisible(find.text('Salvar alterações'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salvar alterações'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Feijão'), findsOneWidget);
  });

  testWidgets('Fechar o editor sem salvar não gera erro', (tester) async {
    await openScreen(tester);
    await controller.addItem('Arroz', null);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Arroz'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Fechar'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Editar item'), findsNothing);
  });

  testWidgets('Editar mantém e aceita quantidade decimal', (tester) async {
    await openScreen(tester);
    await controller.addItem(
      'Queijo',
      null,
      quantityValue: 1.5,
      quantityUnit: 'kg',
      priceValue: 10,
      priceUnit: 'kg',
      totalValue: 15,
    );
    await tester.pumpAndSettle();
    expect(find.text('1,5 kg'), findsOneWidget);

    await tester.tap(find.text('Queijo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salvar alterações'));
    await tester.pumpAndSettle();
    expect(controller.allItems.single.quantityValue, 1.5);

    // Salvar logo depois de digitar, sem fechar o teclado
    await tester.tap(find.text('Queijo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1,5'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(QuantityStepper),
        matching: find.byType(TextField),
      ),
      '0,25',
    );
    await tester.tap(find.text('Salvar alterações'));
    await tester.pumpAndSettle();
    final item = controller.allItems.single;
    expect((item.quantityValue, item.totalValue), (0.25, 2.5));
  });

  Future<void> menu(WidgetTester tester, String option) async {
    await tester.tap(find.byTooltip('Ações do item'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(option));
    await tester.pumpAndSettle();
  }

  testWidgets('Menu visível conclui e desmarca o item', (tester) async {
    await openScreen(tester);
    await controller.addItem('Arroz', null);
    await tester.pumpAndSettle();

    await menu(tester, 'Concluir');
    expect(controller.allItems.single.isChecked, true);
    await menu(tester, 'Desmarcar');
    expect(controller.allItems.single.isChecked, false);
  });

  testWidgets('Excluir pelo menu não pede confirmação e pode ser desfeito', (
    tester,
  ) async {
    await openScreen(tester);
    final category = await controller.addCategory('Frutas');
    await controller.addItem('Uva', category.id, quantityValue: 3);
    await tester.pumpAndSettle();

    await menu(tester, 'Excluir');
    expect(find.byType(AlertDialog), findsNothing);
    expect(controller.allItems, isEmpty);

    await tester.tap(find.text('Desfazer'));
    await tester.pumpAndSettle();
    final item = controller.allItems.single;
    expect(
      (item.name, item.categoryId, item.quantityValue),
      ('Uva', category.id, 3),
    );
  });

  testWidgets('Mover e copiar pelo menu', (tester) async {
    await openScreen(tester);
    final category = await controller.addCategory('Frutas');
    await controller.addItem('Uva', null);
    await tester.pumpAndSettle();

    Future<void> choose(String option) async {
      await menu(tester, option);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Frutas'),
        ),
      );
      await tester.pumpAndSettle();
    }

    await choose('Mover');
    expect(controller.allItems.single.categoryId, category.id);
    await choose('Copiar');
    expect(controller.getItemsByCategory(category.id), hasLength(2));
  });

  testWidgets('Valores usam vírgula', (tester) async {
    await openScreen(tester);
    await controller.addItem(
      'Arroz',
      null,
      priceValue: 1234.5,
      totalValue: 1234.5,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('1.234,50'), findsWidgets);
    expect(find.textContaining('1234.50'), findsNothing);
  });

  testWidgets('Menu cabe com texto grande', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.view.physicalSize = const Size(1200, 1100);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await openScreen(tester);
    await controller.addItem('Arroz', null);
    await tester.pumpAndSettle();
    tester.takeException(); // o que já existia na tela não interessa aqui
    await tester.longPress(find.text('Arroz'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Excluir'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Excluir'));
    await tester.pumpAndSettle();
    expect(controller.allItems, isEmpty);
  });
}
