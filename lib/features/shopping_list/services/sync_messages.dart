import '../models/pending_operation.dart';

/// Descreve a alteração para o usuário. [nameOf] busca o nome atual do item,
/// categoria ou lista pelo ID.
String describeOperation(
  PendingOperation op,
  String? Function(String? id) nameOf,
) {
  final payload = op.payload;
  final name =
      (payload['nome'] ?? payload['name'] ?? payload['newName']) as String? ??
      nameOf(op.targetId);
  final quoted = name == null ? '' : ' "$name"';
  return switch (op.type) {
    PendingOperationType.createList => 'Criar a lista$quoted',
    PendingOperationType.renameList => 'Renomear a lista para$quoted',
    PendingOperationType.updateList =>
      payload.containsKey('ordenacao')
          ? 'Mudar a ordem dos itens da lista$quoted'
          : 'Mudar o favorito da lista$quoted',
    PendingOperationType.finalizeList => 'Finalizar a lista$quoted',
    PendingOperationType.deleteList => 'Excluir uma lista',
    PendingOperationType.createCategory => 'Criar a categoria$quoted',
    PendingOperationType.updateCategory => 'Alterar a categoria$quoted',
    PendingOperationType.deleteCategory => 'Excluir uma categoria',
    PendingOperationType.createItem => 'Adicionar o item$quoted',
    PendingOperationType.updateItem => 'Alterar o item$quoted',
    PendingOperationType.deleteItem => 'Excluir um item',
  };
}

/// Explica, sem termos técnicos, por que o banco recusou a alteração.
String describeError(PendingOperation op) {
  final error = op.error ?? '';
  final code = RegExp(r'code: (\w+)').firstMatch(error)?.group(1) ?? '';
  final isCategory =
      op.type == PendingOperationType.createCategory ||
      op.type == PendingOperationType.updateCategory;

  if (code == '23505' && isCategory) {
    return 'Já existe uma categoria com esse nome na lista.';
  }
  if (code == '23503') {
    return 'A lista ou a categoria não existe mais na nuvem.';
  }
  if (code == 'P0001' && error.contains('finalizada')) {
    return 'A lista já foi finalizada e não aceita alterações.';
  }
  if (code == '42501') {
    return 'A lista não existe mais na nuvem ou pertence a outra conta.';
  }
  if (code.startsWith('42') || code.startsWith('PGRST')) {
    return 'A nuvem ainda não aceita este tipo de alteração. Verifique se há '
        'uma versão nova do app.';
  }
  if (code.startsWith('22') || code == '23514' || code == '23502') {
    return 'Algum valor não é aceito. Confira nome, quantidade e preço.';
  }
  return 'A nuvem não aceitou esta alteração.';
}
