/// Ordem dos itens não marcados de uma lista. Os marcados ficam sempre no fim.
enum ItemSort {
  oldest('mais_antigos', 'Mais antigos primeiro'),
  newest('mais_novos', 'Mais novos primeiro'),
  nameAsc('a_z', 'A a Z'),
  nameDesc('z_a', 'Z a A'),
  manual('manual', 'Manual');

  /// Valor gravado no banco e no aparelho.
  final String code;
  final String label;

  const ItemSort(this.code, this.label);

  /// Um valor ausente ou de uma versão mais nova do app vira o padrão.
  static ItemSort fromCode(Object? code) =>
      values.firstWhere((s) => s.code == code, orElse: () => oldest);
}
