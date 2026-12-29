import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../state/shopping_list_controller.dart';
import 'shopping_list_screen.dart';
import 'home_screen.dart';
import 'lists_screen.dart';
import 'history_screen.dart';
import 'search_screen.dart';
import '../widgets/custom_bottom_nav_bar.dart';
import '../widgets/discarded_changes_notice.dart';
import '../widgets/guest_lists_prompt.dart';

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int _currentIndex = 0;
  DateTime? _lastBackPressedAt;

  final List<Widget> _screens = [
    const HomeScreen(),
    const ListsScreen(),
    const Center(child: Text('Add Item Proxy')),
    const SearchScreen(),
    const HistoryScreen(),
  ];

  void _onTabTapped(int index) {
    if (index == 2) return; // Center button handled separately or ignored here
    setState(() {
      _currentIndex = index;
    });
  }

  void _showCreateListDialog(BuildContext context) {
    final controller = context.read<ShoppingListController>();
    final textController = TextEditingController();

    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Nova Lista de Compras'),
        content: TextField(
          controller: textController,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Nome da lista',
            hintText: 'Ex: Compras do mês, Feira...',
            border: OutlineInputBorder(),
          ),
          textCapitalization: TextCapitalization.words,
          onSubmitted: (value) {
            if (value.trim().isNotEmpty) {
              _createList(context, controller, value.trim());
              Navigator.of(dialogContext).pop();
            }
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () {
              final name = textController.text.trim();
              if (name.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('O nome da lista não pode estar vazio'),
                  ),
                );
                return;
              }

              // Check for duplicates
              final isDuplicate = controller.shoppingLists.any(
                (list) => list.name.toLowerCase() == name.toLowerCase(),
              );

              if (isDuplicate) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Já existe uma lista com este nome'),
                  ),
                );
                return;
              }

              _createList(context, controller, name);
              Navigator.of(dialogContext).pop();
            },
            child: const Text('Criar'),
          ),
        ],
      ),
    );
  }

  void _createList(
    BuildContext context,
    ShoppingListController controller,
    String name,
  ) async {
    // Returns the Supabase UUID for authenticated users, or the local
    // temporary ID for guest users. Also indicates if the operation was
    // queued for offline sync.
    final result = await controller.addShoppingList(name);

    // Show offline notification if the list was queued for sync
    if (result.wasQueuedForSync && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Lista salva localmente. Será sincronizada quando a conexão for restaurada.',
          ),
          duration: Duration(seconds: 4),
        ),
      );
    }

    // Set it as active and navigate to it
    await controller.setActiveList(result.id);

    if (context.mounted) {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (context) => const ShoppingListScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;

        // 1. If not on Home tab, go to Home tab
        if (_currentIndex != 0) {
          setState(() {
            _currentIndex = 0;
          });
          return;
        }

        // 2. If on Home tab, check for double-back-to-exit
        final now = DateTime.now();
        if (_lastBackPressedAt == null ||
            now.difference(_lastBackPressedAt!) > const Duration(seconds: 2)) {
          _lastBackPressedAt = now;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Pressione novamente para sair'),
              duration: Duration(seconds: 2),
            ),
          );
          return;
        }

        // 3. Exit the app
        await SystemNavigator.pop();
      },
      child: Scaffold(
        body: GuestListsPrompt(
          child: DiscardedChangesNotice(
            child: IndexedStack(index: _currentIndex, children: _screens),
          ),
        ),
        bottomNavigationBar: CustomBottomNavBar(
          currentIndex: _currentIndex,
          onTap: _onTabTapped,
          onCenterTap: () => _showCreateListDialog(context),
        ),
        extendBody:
            true, // Allows the body to go behind the transparent/floating nav bar
      ),
    );
  }
}

class PlaceholderScreen extends StatelessWidget {
  final String title;
  final IconData icon;

  const PlaceholderScreen({super.key, required this.title, required this.icon});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Scaffold(
      appBar: AppBar(title: Text(title), backgroundColor: Colors.transparent),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 80, color: colorScheme.onSurface.withOpacity(0.1)),
            const SizedBox(height: 16),
            Text(
              '$title Screen',
              style: textTheme.titleLarge?.copyWith(
                color: colorScheme.onSurface.withOpacity(0.5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
