import 'package:intl/intl.dart';

final _reais = NumberFormat.currency(locale: 'pt_BR', symbol: r'R$');

/// Valor em reais, como em "R$ 1.234,50".
String formatCurrency(double value) => _reais.format(value);
