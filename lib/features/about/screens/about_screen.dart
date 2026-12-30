import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Nome, versão e licenças do app.
class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key});

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  late final Future<PackageInfo> _info = PackageInfo.fromPlatform();

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Sobre o app')),
      body: FutureBuilder(
        future: _info,
        builder: (context, snapshot) {
          final version = snapshot.data?.version;
          return ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text('Organiza', style: textTheme.headlineMedium),
              const SizedBox(height: 4),
              Text(version == null ? '' : 'Versão $version'),
              const SizedBox(height: 24),
              Text(
                'Crie listas de compras, organize os itens por categoria, '
                'acompanhe o total enquanto compra e guarde o histórico do que '
                'gastou.',
                style: textTheme.bodyLarge,
              ),
              const SizedBox(height: 12),
              Text(
                'O app funciona sem conexão. Com uma conta, suas listas também '
                'aparecem nos seus outros aparelhos.',
                style: textTheme.bodyLarge,
              ),
              const SizedBox(height: 24),
              OutlinedButton(
                onPressed: () => showLicensePage(
                  context: context,
                  applicationName: 'Organiza',
                  applicationVersion: version,
                ),
                child: const Text('Licenças de software'),
              ),
            ],
          );
        },
      ),
    );
  }
}
