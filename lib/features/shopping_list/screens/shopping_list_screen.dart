import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:checklist_app/main.dart';
import '../state/shopping_list_controller.dart';
import 'finalize_list_screen.dart';
import '../widgets/category_section.dart';
import '../widgets/cloud_refresh.dart';
import '../widgets/shopping_list_summary_card.dart';
import '../widgets/add_items_sheet.dart';
import '../widgets/edit_item_sheet.dart';
import '../models/item_sort.dart';
import '../models/shopping_item.dart';

/// Tela principal da lista de compras
///
/// Exibe:
/// - Seção "Sem categoria" (sempre visível)
/// - Todas as categorias criadas pelo usuário
/// - FAB para adicionar nova categoria
class ShoppingListScreen extends StatefulWidget {
  final String? focusCategoryId;
  final String? focusItemId;

  const ShoppingListScreen({super.key, this.focusCategoryId, this.focusItemId});

  @override
  State<ShoppingListScreen> createState() => _ShoppingListScreenState();
}

class _ShoppingListScreenState extends State<ShoppingListScreen> {
  final Map<String, GlobalKey> _categoryKeys = {};
  final Map<String, GlobalKey> _itemKeys = {};
  bool _hasScrolledToFocus = false;
  String? _highlightedItemId;
  String? _highlightedCategoryId;

  @override
  void initState() {
    super.initState();
    if (widget.focusCategoryId != null || widget.focusItemId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToFocus());
    }
  }

  void _scrollToFocus() {
    if (!mounted || _hasScrolledToFocus) return;

    final controller = context.read<ShoppingListController>();
    String? targetCategoryId = widget.focusCategoryId;
    String? targetItemId = widget.focusItemId;

    if (targetItemId != null) {
      final item = controller.allItems.firstWhere(
        (i) => i.id == targetItemId,
        orElse: () => ShoppingItem(id: '', name: '', createdAt: DateTime.now()),
      );
      if (item.id.isNotEmpty) {
        final itemCategoryId = item.categoryId ?? semCategoriaId;
        targetCategoryId = itemCategoryId;
        // Ensure category is expanded
        if (controller.isCategoryCollapsed(itemCategoryId)) {
          controller.toggleCategoryCollapse(itemCategoryId);
        }
      }
    } else if (targetCategoryId != null) {
      // Ensure category is expanded
      if (controller.isCategoryCollapsed(targetCategoryId)) {
        controller.toggleCategoryCollapse(targetCategoryId);
      }
    }

    // Wait for expansion animation/layout
    Future.delayed(const Duration(milliseconds: 300), () {
      if (!mounted) return;

      final targetKey = targetItemId != null
          ? _itemKeys[targetItemId]
          : _categoryKeys[targetCategoryId];

      if (targetKey != null && targetKey.currentContext != null) {
        Scrollable.ensureVisible(
          targetKey.currentContext!,
          duration: const Duration(milliseconds: 500),
          curve: Curves.easeInOut,
          alignment: 0.1,
        );

        setState(() {
          _hasScrolledToFocus = true;
          _highlightedItemId = targetItemId;
          _highlightedCategoryId = targetItemId == null
              ? targetCategoryId
              : null;
        });

        // Clear highlight after a delay
        Future.delayed(const Duration(milliseconds: 700), () {
          if (mounted) {
            setState(() {
              _highlightedItemId = null;
              _highlightedCategoryId = null;
            });
          }
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Consumer<ShoppingListController>(
      builder: (context, controller, _) {
        final activeList = controller.activeList;
        final listName = activeList?.name ?? 'Lista de Compras';

        return Scaffold(
          body: SafeArea(
            child: controller.isLoading
                ? const Center(child: CircularProgressIndicator())
                : Column(
                    children: [
                      ShoppingListSummaryCard(
                        onRename: () => _showRenameListDialog(
                          context,
                          controller,
                          activeList?.id,
                          listName,
                        ),
                        onBack: () => Navigator.of(context).pop(),
                      ),
                      Expanded(
                        child: CloudRefresh(
                          child: CustomScrollView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            slivers: [
                              SliverPadding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                ),
                                sliver: SliverList(
                                  delegate: SliverChildListDelegate([
                                    CategorySection(
                                      key: _categoryKeys.putIfAbsent(
                                        'sem-categoria',
                                        () => GlobalKey(),
                                      ),
                                      category: controller.semCategoria,
                                      items: controller.getItemsByCategory(
                                        'sem-categoria',
                                      ),
                                      isCollapsed: controller
                                          .isCategoryCollapsed('sem-categoria'),
                                      onToggleCollapse: () =>
                                          controller.toggleCategoryCollapse(
                                            'sem-categoria',
                                          ),
                                      onAddItem: () => showAddItemsSheet(
                                        context,
                                        'sem-categoria',
                                      ),
                                      onEditCategory: () {},
                                      onToggleItemCheck:
                                          controller.toggleItemCheck,
                                      onEditItem: (itemId) => showEditItemSheet(
                                        context,
                                        controller.allItems.firstWhere(
                                          (i) => i.id == itemId,
                                        ),
                                      ),
                                      onDeleteItem: (itemId) {
                                        final item = controller.allItems
                                            .firstWhere((i) => i.id == itemId);
                                        _performDeleteWithSnackBar(
                                          context,
                                          controller,
                                          item,
                                        );
                                      },
                                      onReorderItem:
                                          controller.itemSort == ItemSort.manual
                                          ? controller.reorderItem
                                          : null,
                                      onSwipeComplete: (item) =>
                                          controller.markItemChecked(item.id),
                                      onSwipeDelete: (item) =>
                                          _handleSwipeDelete(
                                            context,
                                            controller,
                                            item,
                                          ),
                                      onMoveItem: (itemId) =>
                                          _showCategoryPicker(context, (
                                            catId,
                                          ) async {
                                            await controller.moveItemToCategory(
                                              itemId,
                                              catId,
                                            );
                                          }),
                                      onCopyItem: (itemId) =>
                                          _showCategoryPicker(context, (
                                            catId,
                                          ) async {
                                            await controller.copyItemToCategory(
                                              itemId,
                                              catId,
                                            );
                                          }),
                                      itemKeys: _itemKeys,
                                      highlightedItemId: _highlightedItemId,
                                      highlightedCategoryId:
                                          _highlightedCategoryId,
                                    ),
                                  ]),
                                ),
                              ),
                              SliverPadding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                ),
                                sliver: SliverReorderableList(
                                  itemCount: controller.categories.length,
                                  onReorder: (oldIndex, newIndex) {
                                    controller.reorderCategories(
                                      oldIndex,
                                      newIndex,
                                    );
                                  },
                                  itemBuilder: (context, index) {
                                    final category =
                                        controller.categories[index];
                                    final items = controller.getItemsByCategory(
                                      category.id,
                                    );
                                    final isCollapsed = controller
                                        .isCategoryCollapsed(category.id);

                                    final isCompleted = controller
                                        .isCategoryCompleted(category.id);

                                    return Material(
                                      key: ValueKey(category.id),
                                      color: Colors.transparent,
                                      child: CategorySection(
                                        key: _categoryKeys.putIfAbsent(
                                          category.id,
                                          () => GlobalKey(),
                                        ),
                                        category: category,
                                        items: items,
                                        isCollapsed: isCollapsed,
                                        onToggleCollapse: () =>
                                            controller.toggleCategoryCollapse(
                                              category.id,
                                            ),
                                        onAddItem: () => showAddItemsSheet(
                                          context,
                                          category.id,
                                        ),
                                        onEditCategory: () =>
                                            _showEditCategoryDialog(
                                              context,
                                              category.id,
                                              category.name,
                                            ),
                                        onToggleItemCheck:
                                            controller.toggleItemCheck,
                                        onEditItem: (itemId) =>
                                            showEditItemSheet(
                                              context,
                                              controller.allItems.firstWhere(
                                                (i) => i.id == itemId,
                                              ),
                                            ),
                                        onDeleteItem: (itemId) {
                                          final item = controller.allItems
                                              .firstWhere(
                                                (i) => i.id == itemId,
                                              );
                                          _performDeleteWithSnackBar(
                                            context,
                                            controller,
                                            item,
                                          );
                                        },
                                        onReorderItem:
                                            controller.itemSort ==
                                                ItemSort.manual
                                            ? controller.reorderItem
                                            : null,
                                        onSwipeComplete: (item) =>
                                            controller.markItemChecked(item.id),
                                        onSwipeDelete: (item) =>
                                            _handleSwipeDelete(
                                              context,
                                              controller,
                                              item,
                                            ),
                                        onMoveItem: (itemId) =>
                                            _showCategoryPicker(context, (
                                              catId,
                                            ) async {
                                              await controller
                                                  .moveItemToCategory(
                                                    itemId,
                                                    catId,
                                                  );
                                            }),
                                        onCopyItem: (itemId) =>
                                            _showCategoryPicker(context, (
                                              catId,
                                            ) async {
                                              await controller
                                                  .copyItemToCategory(
                                                    itemId,
                                                    catId,
                                                  );
                                            }),
                                        showDragHandle: !isCompleted,
                                        headerWrapper: !isCompleted
                                            ? (header) =>
                                                  ReorderableDelayedDragStartListener(
                                                    index: index,
                                                    child: header,
                                                  )
                                            : null,
                                        itemKeys: _itemKeys,
                                        highlightedItemId: _highlightedItemId,
                                        highlightedCategoryId:
                                            _highlightedCategoryId,
                                      ),
                                    );
                                  },
                                ),
                              ),
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    24,
                                    16,
                                    120,
                                  ),
                                  child: ElevatedButton.icon(
                                    onPressed: controller.checkedItemsCount > 0
                                        ? () {
                                            Navigator.of(context).push(
                                              MaterialPageRoute(
                                                builder: (context) =>
                                                    const FinalizeListScreen(),
                                              ),
                                            );
                                          }
                                        : null,
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: colorScheme
                                          .secondary, // Accent Turquoise for CTA
                                      foregroundColor:
                                          theme.brightness == Brightness.light
                                          ? Colors.white
                                          : colorScheme.onSecondary,
                                      disabledBackgroundColor: colorScheme
                                          .onSurface
                                          .withOpacity(0.05),
                                      disabledForegroundColor: colorScheme
                                          .onSurface
                                          .withOpacity(0.38),
                                      minimumSize: const Size(
                                        double.infinity,
                                        56,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(30),
                                      ),
                                      elevation: 4,
                                    ),
                                    label: const Text(
                                      'Finalizar lista',
                                      style: TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    icon: const Icon(
                                      Icons.check_circle_outline_rounded,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
          floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => _showAddCategoryDialog(context),
            backgroundColor:
                colorScheme.primary, // Dark Blue/Turquoise for primary button
            foregroundColor: theme.brightness == Brightness.light
                ? Colors.white
                : colorScheme.onPrimary,
            elevation: 8,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(30),
            ),
            label: const Text(
              'Nova Categoria',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            icon: const Icon(Icons.add_rounded),
          ),
        );
      },
    );
  }

  /// Exibe dialog para renomear a lista de compras
  void _showRenameListDialog(
    BuildContext context,
    ShoppingListController controller,
    String? listId,
    String currentName,
  ) {
    if (listId == null) return;
    final textController = TextEditingController(text: currentName);

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Renomear Lista'),
        content: TextField(
          controller: textController,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Nome da lista',
            hintText: 'Ex: Compras do mês, Feira...',
          ),
          textCapitalization: TextCapitalization.words,
          onSubmitted: (value) async {
            if (value.trim().isNotEmpty) {
              await controller.renameShoppingList(listId, value.trim());
              Navigator.of(context).pop();
            }
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () async {
              final name = textController.text.trim();
              if (name.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('O nome da lista não pode estar vazio'),
                  ),
                );
                return;
              }
              await controller.renameShoppingList(listId, name);
              Navigator.of(context).pop();
            },
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
  }

  void _handleSwipeDelete(
    BuildContext context,
    ShoppingListController controller,
    ShoppingItem item,
  ) {
    _performDeleteWithSnackBar(context, controller, item);
  }

  /// Centralized delete + SnackBar + Undo helper
  void _performDeleteWithSnackBar(
    BuildContext context,
    ShoppingListController controller,
    ShoppingItem item,
  ) {
    controller.removeItem(item.id);

    final messenger =
        scaffoldMessengerKey.currentState ?? ScaffoldMessenger.of(context);
    messenger.removeCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: const Text('Item removido'),
        duration: const Duration(seconds: 5),
        persist: false,
        action: SnackBarAction(
          label: 'Desfazer',
          onPressed: () {
            controller.restoreItem(item);
          },
          //onPressed: () => controller.restoreItem(item),
        ),
      ),
    );
  }

  /// Exibe dialog para adicionar nova categoria
  void _showAddCategoryDialog(BuildContext context) {
    final controller = context.read<ShoppingListController>();
    final textController = TextEditingController();

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Nova Categoria'),
        content: TextField(
          controller: textController,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Nome da categoria',
            hintText: 'Ex: Mercearia, Hortifruti...',
          ),
          textCapitalization: TextCapitalization.words,
          onSubmitted: (value) async {
            if (value.trim().isNotEmpty) {
              final trimmedName = value.trim();
              // Verifica se o nome já existe
              final isDuplicate = controller.categories.any(
                (cat) => cat.name.toLowerCase() == trimmedName.toLowerCase(),
              );

              if (isDuplicate) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Já existe uma categoria com este nome'),
                  ),
                );
                return;
              }

              final result = await controller.addCategory(trimmedName);

              // Show offline notification if category was queued for sync
              if (result.wasQueuedForSync && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Você está offline. A categoria será sincronizada quando a conexão for restaurada.',
                    ),
                    duration: Duration(seconds: 4),
                  ),
                );
              }

              if (context.mounted) {
                Navigator.of(context).pop();
              }
            }
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () async {
              final name = textController.text.trim();
              if (name.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('O nome da categoria não pode estar vazio'),
                  ),
                );
                return;
              }

              // Verifica se o nome já existe
              final isDuplicate = controller.categories.any(
                (cat) => cat.name.toLowerCase() == name.toLowerCase(),
              );

              if (isDuplicate) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Já existe uma categoria com este nome'),
                  ),
                );
                return;
              }

              final result = await controller.addCategory(name);

              // Show offline notification if category was queued for sync
              if (result.wasQueuedForSync && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Você está offline. A categoria será sincronizada quando a conexão for restaurada.',
                    ),
                    duration: Duration(seconds: 4),
                  ),
                );
              }

              if (context.mounted) {
                Navigator.of(context).pop();
              }
            },
            child: const Text('Adicionar'),
          ),
        ],
      ),
    );
  }

  /// Exibe dialog para editar categoria existente
  void _showEditCategoryDialog(
    BuildContext context,
    String categoryId,
    String currentName,
  ) {
    final controller = context.read<ShoppingListController>();
    final textController = TextEditingController(text: currentName);

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Editar Categoria'),
        content: TextField(
          controller: textController,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Nome da categoria',
            hintText: 'Ex: Mercearia, Hortifruti...',
          ),
          textCapitalization: TextCapitalization.words,
          onSubmitted: (value) {
            if (value.trim().isNotEmpty) {
              final trimmedName = value.trim();
              // Verifica se o nome já existe em outra categoria
              final isDuplicate = controller.categories.any(
                (cat) =>
                    cat.id != categoryId &&
                    cat.name.toLowerCase() == trimmedName.toLowerCase(),
              );

              if (isDuplicate) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Já existe uma categoria com este nome'),
                  ),
                );
                return;
              }

              controller.editCategory(categoryId, trimmedName);
              Navigator.of(context).pop();
            }
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () {
              final name = textController.text.trim();
              if (name.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('O nome da categoria não pode estar vazio'),
                  ),
                );
                return;
              }

              // Verifica se o nome já existe em outra categoria
              final isDuplicate = controller.categories.any(
                (cat) =>
                    cat.id != categoryId &&
                    cat.name.toLowerCase() == name.toLowerCase(),
              );

              if (isDuplicate) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Já existe uma categoria com este nome'),
                  ),
                );
                return;
              }

              controller.editCategory(categoryId, name);
              Navigator.of(context).pop();
            },
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
  }

  /// Shared category picker used for Move/Copy operations
  void _showCategoryPicker(
    BuildContext context,
    Function(String? categoryId) onSelected,
  ) {
    final controller = context.read<ShoppingListController>();
    final categories = <dynamic>[];
    final sem = controller.semCategoria;
    if (sem != null) categories.add(sem);
    categories.addAll(controller.categories);

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Escolha a categoria'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: categories.length,
            itemBuilder: (context, index) {
              final cat = categories[index];
              return ListTile(
                leading: CircleAvatar(backgroundColor: cat.color, radius: 10),
                title: Text(cat.name),
                onTap: () {
                  Navigator.of(context).pop();
                  onSelected(cat.id);
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
        ],
      ),
    );
  }
}
