import 'package:checklist_app/core/services/user_identity_service.dart';
import 'package:checklist_app/core/theme/app_theme.dart';
import 'package:checklist_app/features/shopping_list/data/shopping_repository.dart';
import 'package:checklist_app/features/shopping_list/screens/shopping_list_screen.dart';
import 'package:checklist_app/features/shopping_list/state/shopping_list_controller.dart';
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

  testWidgets('Adicionar item em "Sem categoria" fecha o editor sem erro', (
    tester,
  ) async {
    await openScreen(tester);

    await tester.tap(find.byTooltip('Adicionar item').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Arroz');
    await tester.ensureVisible(find.text('Adicionar Item'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Adicionar Item'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Novo Item'), findsNothing);
    expect(find.text('Arroz'), findsOneWidget);
  });

  testWidgets('Editar item fecha o editor sem erro', (tester) async {
    await openScreen(tester);
    await controller.addItem('Arroz', null);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Editar item'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Feijão');
    await tester.ensureVisible(find.text('Salvar Alterações'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salvar Alterações'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Feijão'), findsOneWidget);
  });

  testWidgets('Fechar o editor sem salvar não gera erro', (tester) async {
    await openScreen(tester);

    await tester.tap(find.byTooltip('Adicionar item').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Novo Item'), findsNothing);
  });
}
