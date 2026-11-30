import 'package:flutter/material.dart';

/// Altura de um card da tela Início. Nos cards de valor (saldo, receitas,
/// pendências...) é a altura mínima; nos de lista (orçamentos, vencimentos,
/// faturas...) é a altura fixa, com rolagem por dentro.
enum HomeCardHeight {
  auto('Automática', null),
  small('Pequena', 110),
  medium('Média', 200),
  large('Grande', 320),
  xlarge('Extra grande', 460);

  final String label;
  final double? pixels;
  const HomeCardHeight(this.label, this.pixels);
}

/// Larguras oferecidas, em colunas de uma grade de 12.
const homeCardWidths = <int, String>{
  3: '1/4 da tela',
  4: '1/3 da tela',
  6: 'Metade',
  8: '2/3 da tela',
  9: '3/4 da tela',
  12: 'Largura inteira',
};

/// Card que pode aparecer na tela Início.
class HomeCardDef {
  final String id;
  final String label;
  final IconData icon;

  /// Largura padrão (colunas de 12).
  final int span;

  /// O usuário pode escolher a altura (o painel de gráficos tem o tamanho de
  /// cada gráfico em "Personalizar painel").
  final bool canResizeHeight;

  const HomeCardDef(
    this.id,
    this.label,
    this.icon, {
    this.span = 12,
    this.canResizeHeight = true,
  });
}

/// Cards da tela Início, na ordem padrão.
const homeCardDefs = <HomeCardDef>[
  HomeCardDef('balance', 'Saldo atual', Icons.account_balance_wallet_outlined),
  HomeCardDef('pending', 'Pendências do mês', Icons.pending_actions_outlined),
  HomeCardDef('income', 'Receitas', Icons.south_west, span: 6),
  HomeCardDef('expenses', 'Despesas', Icons.north_east, span: 6),
  HomeCardDef('adjustment', 'Ajuste manual (mês fechado)', Icons.tune),
  HomeCardDef('net', 'Resultado do mês', Icons.balance),
  HomeCardDef(
    'dashboard',
    'Painel de gráficos',
    Icons.space_dashboard_outlined,
    canResizeHeight: false,
  ),
  HomeCardDef('budgets', 'Orçamentos do mês', Icons.donut_large_outlined),
  HomeCardDef('goals', 'Metas de economia', Icons.flag_outlined),
  HomeCardDef('upcoming', 'Próximos vencimentos', Icons.event_outlined),
  HomeCardDef('cardBills', 'Faturas de cartão', Icons.credit_card),
  HomeCardDef('commitments', 'Compromissos', Icons.autorenew),
];

HomeCardDef? homeCardDef(String id) {
  for (final d in homeCardDefs) {
    if (d.id == id) return d;
  }
  return null;
}

/// Escolha do usuário para um card: largura, altura e se está oculto.
class HomeCardPref {
  final String id;
  final int span;
  final HomeCardHeight height;
  final bool hidden;

  const HomeCardPref(
    this.id, {
    required this.span,
    this.height = HomeCardHeight.auto,
    this.hidden = false,
  });

  factory HomeCardPref.defaults(HomeCardDef d) =>
      HomeCardPref(d.id, span: d.span);

  HomeCardPref copyWith({int? span, HomeCardHeight? height, bool? hidden}) =>
      HomeCardPref(
        id,
        span: span ?? this.span,
        height: height ?? this.height,
        hidden: hidden ?? this.hidden,
      );

  Map<String, Object?> toJson() => {
    'id': id,
    'span': span,
    if (height != HomeCardHeight.auto) 'height': height.name,
    if (hidden) 'hidden': true,
  };

  @override
  bool operator ==(Object other) =>
      other is HomeCardPref &&
      other.id == id &&
      other.span == span &&
      other.height == height &&
      other.hidden == hidden;

  @override
  int get hashCode => Object.hash(id, span, height, hidden);
}

/// Organização da tela Início escolhida pelo usuário
/// ([AppSettings.homeLayout]): ordem, largura, altura e cards ocultos.
class HomeLayout {
  final List<HomeCardPref> cards;
  const HomeLayout(this.cards);

  static HomeLayout get defaults =>
      HomeLayout([for (final d in homeCardDefs) HomeCardPref.defaults(d)]);

  /// Lê o que foi salvo. Ignora cards que não existem mais e acrescenta, no
  /// fim, os cards novos do app que o usuário ainda não viu.
  static HomeLayout resolve(List<Object?>? saved) {
    if (saved == null || saved.isEmpty) return defaults;
    final out = <HomeCardPref>[];
    final seen = <String>{};
    for (final raw in saved) {
      if (raw is! Map) continue;
      final id = raw['id'];
      if (id is! String || seen.contains(id)) continue;
      final def = homeCardDef(id);
      if (def == null) continue;
      seen.add(id);
      final span = (raw['span'] as num?)?.toInt();
      out.add(
        HomeCardPref(
          id,
          span: span != null && span >= 1 && span <= 12 ? span : def.span,
          height: HomeCardHeight.values.firstWhere(
            (h) => h.name == raw['height'],
            orElse: () => HomeCardHeight.auto,
          ),
          hidden: raw['hidden'] == true,
        ),
      );
    }
    for (final d in homeCardDefs) {
      if (!seen.contains(d.id)) out.add(HomeCardPref.defaults(d));
    }
    return HomeLayout(out);
  }

  List<Object?> toJson() => [for (final c in cards) c.toJson()];

  bool get isDefault {
    final d = defaults.cards;
    if (d.length != cards.length) return false;
    for (var i = 0; i < d.length; i++) {
      if (d[i] != cards[i]) return false;
    }
    return true;
  }

  HomeCardPref of(String id) => cards.firstWhere((c) => c.id == id);

  HomeLayout update(String id, HomeCardPref Function(HomeCardPref) f) =>
      HomeLayout([for (final c in cards) c.id == id ? f(c) : c]);

  /// Move o card [delta] posições (negativo = para cima/esquerda).
  HomeLayout move(String id, int delta) {
    final list = [...cards];
    final i = list.indexWhere((c) => c.id == id);
    if (i < 0) return this;
    final j = (i + delta).clamp(0, list.length - 1);
    if (i == j) return this;
    final c = list.removeAt(i);
    list.insert(j, c);
    return HomeLayout(list);
  }

  /// Colunas (de 12) que o card ocupa numa tela com [width] pixels: no
  /// celular os cards estreitos viram metade e os largos, linha inteira.
  static int effectiveSpan(int span, double width) {
    if (width < 600) return span <= 6 ? 6 : 12;
    if (width < 900 && span < 4) return 4;
    return span;
  }
}
