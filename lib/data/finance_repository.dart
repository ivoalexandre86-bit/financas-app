import 'package:sembast/sembast.dart';

import '../domain/engine/financial_engine.dart';
import '../domain/models/dashboard.dart';
import '../domain/models/entities.dart';
import '../domain/models/month_closing.dart';
import '../domain/models/other_entry.dart';
import '../domain/models/simulation.dart';
import 'db_factory.dart';

/// Coleções persistidas. Os nomes espelham as tabelas do PostgreSQL
/// (ver `backend/db/migrations`).
enum Coll {
  accounts,
  cards,
  categories,
  projects,
  transactions,
  recurringTransactions,
  installmentGroups,
  invoicePayments,
  openFinanceConnections,
  externalTransactions,
  dashboards,
  simulations,
  otherEntries,
  people,
  budgets,
  goals,
  categoryRules,
  assets,
  monthClosings,
  scenarios,
  debts,
  debtScenarios,
  establishments,
}

/// Nome da "coleção" das configurações do app na nuvem (registro `app`).
const settingsColl = 'settings';

/// Uma operação de escrita (upsert ou delete) para gravação em lote.
class WriteOp {
  final Coll coll;
  final String id;
  final Map<String, Object?>? json; // null = excluir
  const WriteOp.put(this.coll, this.id, Map<String, Object?> this.json);
  const WriteOp.delete(this.coll, this.id) : json = null;
}

/// Contrato de persistência dos dados financeiros de **um** usuário.
///
/// A implementação local ([LocalFinanceRepository]) usa um banco por
/// usuário, garantindo isolamento físico dos dados. Uma implementação REST
/// (fase 3) pode substituí-la sem alterar o restante do app.
abstract class FinanceRepository {
  Future<FinanceData> load();
  Future<List<OpenFinanceConnection>> loadConnections();
  Future<List<ExternalTransaction>> loadExternalTransactions();
  Future<List<Dashboard>> loadDashboards();
  Future<List<Simulation>> loadSimulations();
  Future<List<OtherEntry>> loadOtherEntries();
  Future<List<Person>> loadPeople();

  /// Registros brutos de uma coleção (para coleções sem método próprio,
  /// como orçamentos e metas).
  Future<List<Map<String, Object?>>> loadRaw(Coll c);
  Future<void> write(List<WriteOp> ops);
  Future<void> saveSettings(AppSettings settings);
  Future<void> close();
  Future<void> destroy();
}

class LocalFinanceRepository implements FinanceRepository {
  final String userId;
  Database? _db;

  /// [opener] permite testes com banco em memória.
  LocalFinanceRepository(this.userId, {this.opener});
  final Future<Database> Function()? opener;

  String get _dbName => 'financas_user_$userId.db';
  final _settings = StoreRef<String, Map<String, Object?>>('settings');

  StoreRef<String, Map<String, Object?>> _store(Coll c) =>
      StoreRef<String, Map<String, Object?>>(c.name);

  Future<Database> get db async =>
      _db ??= await (opener?.call() ?? openAppDatabase(_dbName));

  Future<List<T>> _all<T>(Coll c, T Function(Map<String, Object?>) f) async {
    final recs = await _store(c).find(await db);
    return recs.map((r) => f(Map<String, Object?>.from(r.value))).toList();
  }

  @override
  Future<FinanceData> load() async {
    final s = await _settings.record('app').get(await db);
    return FinanceData(
      accounts: await _all(Coll.accounts, Account.fromJson),
      cards: await _all(Coll.cards, CreditCard.fromJson),
      categories: await _all(Coll.categories, FinCategory.fromJson),
      projects: await _all(Coll.projects, Project.fromJson),
      transactions: await _all(Coll.transactions, FinTransaction.fromJson),
      recurringRules: await _all(
        Coll.recurringTransactions,
        RecurringRule.fromJson,
      ),
      installmentGroups: await _all(
        Coll.installmentGroups,
        InstallmentGroup.fromJson,
      ),
      invoicePayments: await _all(
        Coll.invoicePayments,
        InvoicePayment.fromJson,
      ),
      settings: s == null
          ? const AppSettings()
          : AppSettings.fromJson(Map<String, Object?>.from(s)),
      monthClosings: await _all(Coll.monthClosings, MonthClosing.fromJson),
    );
  }

  @override
  Future<List<OpenFinanceConnection>> loadConnections() =>
      _all(Coll.openFinanceConnections, OpenFinanceConnection.fromJson);

  @override
  Future<List<ExternalTransaction>> loadExternalTransactions() =>
      _all(Coll.externalTransactions, ExternalTransaction.fromJson);

  @override
  Future<List<Dashboard>> loadDashboards() =>
      _all(Coll.dashboards, Dashboard.fromJson);

  @override
  Future<List<Simulation>> loadSimulations() =>
      _all(Coll.simulations, Simulation.fromJson);

  @override
  Future<List<OtherEntry>> loadOtherEntries() =>
      _all(Coll.otherEntries, OtherEntry.fromJson);

  @override
  Future<List<Person>> loadPeople() => _all(Coll.people, Person.fromJson);

  @override
  Future<List<Map<String, Object?>>> loadRaw(Coll c) => _all(c, (j) => j);

  /// Grava todas as operações atomicamente (tudo ou nada).
  @override
  Future<void> write(List<WriteOp> ops) async {
    if (ops.isEmpty) return;
    await (await db).transaction((txn) async {
      for (final op in ops) {
        final rec = _store(op.coll).record(op.id);
        if (op.json == null) {
          await rec.delete(txn);
        } else {
          await rec.put(txn, op.json!);
        }
      }
    });
  }

  /// Todos os registros, por coleção (inclui as configurações em
  /// [settingsColl]). Usado para enviar os dados à nuvem.
  Future<Map<String, Map<String, Map<String, Object?>>>> dumpDocs() async {
    final d = await db;
    final out = <String, Map<String, Map<String, Object?>>>{};
    for (final c in Coll.values) {
      final recs = await _store(c).find(d);
      if (recs.isEmpty) continue;
      out[c.name] = {
        for (final r in recs) r.key: Map<String, Object?>.from(r.value),
      };
    }
    final s = await _settings.record('app').get(d);
    if (s != null) {
      out[settingsColl] = {'app': Map<String, Object?>.from(s)};
    }
    return out;
  }

  /// Já existe uma cópia local com dados (ex.: de uma sincronização anterior)?
  Future<bool> hasData() async =>
      await _store(Coll.categories).count(await db) > 0;

  /// Substitui todo o conteúdo pelos documentos dados (cópia local da nuvem).
  Future<void> replaceAll(
    Map<String, Map<String, Map<String, Object?>>> docs,
  ) async {
    await (await db).transaction((txn) async {
      for (final c in Coll.values) {
        await _store(c).delete(txn);
        final recs = docs[c.name];
        if (recs == null) continue;
        for (final e in recs.entries) {
          await _store(c).record(e.key).put(txn, e.value);
        }
      }
      final s = docs[settingsColl]?['app'];
      if (s == null) {
        await _settings.record('app').delete(txn);
      } else {
        await _settings.record('app').put(txn, s);
      }
    });
  }

  @override
  Future<void> saveSettings(AppSettings settings) async =>
      _settings.record('app').put(await db, settings.toJson());

  @override
  Future<void> close() async {
    await _db?.close();
    _db = null;
  }

  @override
  Future<void> destroy() async {
    await close();
    await deleteAppDatabase(_dbName);
  }
}
