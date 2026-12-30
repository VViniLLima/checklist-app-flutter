/// Maior quantidade aceita. O banco guarda até três casas decimais.
const double maxQuantity = 99999.999;

/// Quantidade sem zeros desnecessários: "2", "1,5", "0,125".
String formatQuantity(double value) {
  final text = value.toStringAsFixed(3);
  return text.replaceFirst(RegExp(r'\.?0+$'), '').replaceFirst('.', ',');
}

/// Lê "1,5" ou "1.5". Retorna nulo se não for uma quantidade maior que zero.
double? parseQuantity(String text) {
  final value = double.tryParse(text.trim().replaceFirst(',', '.'));
  if (value == null) return null;
  final rounded = double.parse(
    value.clamp(0, maxQuantity).toDouble().toStringAsFixed(3),
  );
  return rounded > 0 ? rounded : null;
}
