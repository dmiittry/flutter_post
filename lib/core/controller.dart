import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'api.dart';
import 'db.dart';
import 'format.dart';
import 'local_waybills.dart';
import 'log.dart';
import 'models.dart';
import 'platform.dart';
import 'report.dart';
import 'sync.dart';
import 'updater.dart';
import 'waybill.dart';

const appVersion = '1.0.5';
const defaultServer = 'https://agroup14.ru';

/// Черновик путевого листа с вкладки «Путевой лист».
class WaybillDraft {
  WaybillDraft({
    required this.route,
    required this.numberPl,
    required this.dateFrom,
    required this.dateTo,
    required this.driver,
    this.driver2,
    this.car,
    this.contractor,
    this.organization = '',
    this.customer = '',
    this.loadingPlace = '',
    this.unloadingPlace = '',
    this.cargo = '',
    this.distance = '',
    this.dispatcher = '',
    this.marsh = '',
  });

  final RoutePreset route;
  final String numberPl;
  final DateTime dateFrom;
  final DateTime dateTo;
  final Driver driver;
  final Driver? driver2;
  final Car? car;
  final Contractor? contractor;
  final String organization;
  final String customer;
  final String loadingPlace;
  final String unloadingPlace;
  final String cargo;
  final String distance;
  final String dispatcher;
  final String marsh;
}

/// Приём ПЛ (сдача водителем): то, что в старой программе вводилось после номера путёвки.
class Acceptance {
  Acceptance({
    this.numberTN = '',
    this.loadingDate,
    this.unloadingDate,
    this.tonn,
    this.comment = '',
    this.returnedAt,
  });

  final String numberTN;
  final DateTime? loadingDate;
  final DateTime? unloadingDate;
  final String? tonn;
  final String comment;

  /// Время сдачи ПЛ. null — оставить как было (правка уже сданного ПЛ).
  final DateTime? returnedAt;
}

class AppController extends ChangeNotifier {
  AppController._(this.db, this.log, this.api, this.dataDir, this.http_);

  final LocalDb db;
  final AppLog log;
  final PostApi api;
  final Directory dataDir;
  final http.Client http_;
  late final sync = SyncService(db, api, log);
  final _uuid = const Uuid();

  static Future<AppController> create() async {
    final support = await getApplicationSupportDirectory();
    await support.create(recursive: true);
    final log = AppLog(Directory('${support.path}${Platform.pathSeparator}logs'));
    final db = LocalDb.open('${support.path}${Platform.pathSeparator}post.sqlite3');
    String id;
    try {
      id = await machineId();
    } catch (e) {
      log.error('Отпечаток ПК', e);
      id = 'unknown';
    }
    final client = http.Client();
    final api = PostApi(baseUrl: db.getString('server_url') ?? defaultServer, machineId: id, appVersion: appVersion, client: client);
    final c = AppController._(db, log, api, support, client);
    c._load();
    log.info('Запуск $appVersion, ${Platform.operatingSystem}');
    unawaited(c.updater.cleanup(appVersion));
    return c;
  }

  /// Для тестов: база в памяти и подставной HTTP-клиент.
  @visibleForTesting
  static AppController test(LocalDb db, http.Client client, Directory dir) {
    final api = PostApi(baseUrl: 'https://test.local', machineId: 'test', appVersion: appVersion, client: client);
    final c = AppController._(db, AppLog(Directory('${dir.path}/logs')), api, dir, client);
    c._load();
    return c;
  }

  // ------------------------------------------------------------ состояние

  Map<String, dynamic>? me;
  bool online = false;
  bool syncing = false;
  bool loading = false;
  String? loadingText;
  String? syncError;
  DateTime? syncedAt;
  bool needLogin = false;
  double uiScale = 1.0;
  final notices = ValueNotifier<String?>(null);

  /// Открыть водителя, ТС или подрядчика на их вкладке (глобальный поиск в шапке).
  final openRef = ValueNotifier<(RefKind, int)?>(null);

  /// Открыть ПЛ на вкладке «Реестр ПЛ» (двойной щелчок в «Последних ПЛ»).
  final openInRegistry = ValueNotifier<RegistryEntry?>(null);

  List<Driver> drivers = [];
  List<Car> cars = [];
  List<Contractor> contractors = [];
  Map<int, Driver> driverById = {};
  Map<int, Car> carById = {};
  Map<int, Contractor> contractorById = {};
  Map<int, Ref> markas = {}, models = {}, organizations = {}, customers = {}, loadingPoints = {}, unloadingPoints = {},
      cargo = {}, seasons = {};
  List<RegistryEntry> registry = [];
  List<RoutePreset> routes = [];

  bool get loggedIn => api.credentials != null;
  String get serverUrl => api.baseUrl;
  String get userName {
    final m = me;
    if (m == null) return '';
    final n = '${m['last_name'] ?? ''} ${m['first_name'] ?? ''}'.trim();
    return n.isNotEmpty ? n : '${m['username'] ?? ''}';
  }

  int get outboxCount => db.countOutbox();
  int get outboxErrors => db.countOutboxErrors();

  Timer? _timer;
  DateTime? _nextRefs;
  bool _tickBusy = false;

  void _load() {
    sync.season = syncSeasonId;
    api.credentials = Credentials.fromJson(_decodeJson(unprotectSecret(db.getString('credentials'))));
    me = db.getJson('me') as Map<String, dynamic>?;
    uiScale = double.tryParse(db.getString('ui_scale') ?? '') ?? 1.0;
    _loadRoutes();
    _reloadRefs();
    _reloadRegistry();
    _reloadLocal();
  }

  // ------------------------------------------------------------ месячные ПЛ легковых и спецтехники (только этот ПК)

  List<LocalPerson> localPeople = [];
  List<LocalWaybill> localWaybills = [];

  void _reloadLocal() {
    localPeople = [for (final (id, j) in db.localRows('local_people')) LocalPerson.fromJson(j, id: id)]
      ..sort((a, b) => norm(a.name).compareTo(norm(b.name)));
    localWaybills = [for (final (id, j) in db.localRows('local_waybills')) LocalWaybill.fromJson(j, id: id)];
  }

  LocalPerson saveLocalPerson(LocalPerson p) {
    if (localPeople.any((x) => x.id != p.id && x.kind == p.kind && norm(x.name) == norm(p.name))) {
      throw StateError('${p.name} уже есть в списке.');
    }
    final id = db.putLocalRow('local_people', p.id, p.toJson());
    _reloadLocal();
    notifyListeners();
    return localPeople.firstWhere((x) => x.id == id);
  }

  void deleteLocalPerson(LocalPerson p) {
    db.deleteLocalRow('local_people', p.id!);
    _reloadLocal();
    notifyListeners();
  }

  /// Машины портала этого вида; если искали и не нашли среди них — любые ТС (вид на портале мог быть не указан).
  List<Car> localCars(LocalKind kind, String query) {
    final own = [for (final c in cars) if (kind.fits(models[c.modelId]?.name ?? '')) c];
    if (query.trim().isEmpty) return own;
    final q = normCar(query), n = norm(query);
    bool hit(Car c) => normCar('${c.number} ${c.board}').contains(q) || norm(carMarka(c.id)).contains(n);
    final found = [for (final c in own) if (hit(c)) c];
    return found.isNotEmpty ? found : [for (final c in cars) if (hit(c)) c].take(50).toList();
  }

  /// Следующий номер: по порядку внутри вида, без повторов и без обнуления.
  int nextLocalNumber(LocalKind kind) =>
      localWaybills.where((w) => w.kind == kind).fold(0, (m, w) => w.numbers.last > m ? w.numbers.last : m) + 1;

  LocalWaybill? localWaybillFor(LocalKind kind, String regNumber, DateTime month) => localWaybills
      .where((w) => w.kind == kind && normCar(w.regNumber) == normCar(regNumber) && w.months.contains(month))
      .firstOrNull;

  /// Первый месяц, на который у машины ещё нет ПЛ, начиная с [from].
  DateTime freeLocalMonth(LocalKind kind, String regNumber, DateTime from) {
    var m = monthStart(from);
    while (localWaybillFor(kind, regNumber, m) != null) {
      m = nextMonth(m);
    }
    return m;
  }

  /// Записать бланк в папку и ПЛ — в отдельный реестр этого ПК. На сайт и в очередь ничего не уходит.
  Future<LocalWaybill> createLocalWaybill(LocalWaybill w) async {
    if (w.number < 1) throw StateError('Укажите номер ПЛ.');
    final clash = localWaybills
        .where((x) => x.kind == w.kind && x.id != w.id && x.numbers.any(w.numbers.contains))
        .firstOrNull;
    if (clash != null) throw StateError('Номер занят: ${clash.numberText} уже есть в реестре (${clash.regNumber}).');
    final path = await _writeLocalWaybill(w);
    final id = db.putLocalRow('local_waybills', w.id, {...w.toJson(), 'file': path});
    db.setString('local_mechanic', w.mechanic.trim());
    if (w.kind == LocalKind.spec) db.setString('local_car_text:${normCar(w.regNumber)}', w.carText.trim());
    log.info('ПЛ ${w.numberText} (${w.kind.title}) создан: ${w.regNumber}, ${w.monthText}');
    _reloadLocal();
    notifyListeners();
    return localWaybills.firstWhere((x) => x.id == id);
  }

  Future<String> _writeLocalWaybill(LocalWaybill w) async {
    final data = await rootBundle.load(w.kind.asset);
    final bytes = fillLocalWaybill(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), w);
    final dir = await localFolder(w.kind);
    final file = File('${dir.path}${Platform.pathSeparator}${w.fileName}');
    await file.writeAsBytes(bytes, flush: true);
    if (openAfterCreate) await openFile(file.path);
    return file.path;
  }

  /// Подпапка «Легковые» или «Спецтехника» в папке путевых листов (создаётся, если её нет).
  Future<Directory> localFolder(LocalKind kind) async =>
      Directory('${await outputDir()}${Platform.pathSeparator}${kind.folder}').create(recursive: true);

  /// Бланк ещё раз: по записи реестра, даже если файл удалили.
  Future<String> reprintLocalWaybill(LocalWaybill w) => _writeLocalWaybill(w);

  /// Убрать ПЛ из реестра этого ПК. Файл Excel остаётся в папке.
  void deleteLocalWaybill(LocalWaybill w) {
    db.deleteLocalRow('local_waybills', w.id!);
    _reloadLocal();
    notifyListeners();
  }

  String get localMechanic => db.getString('local_mechanic') ?? '';

  /// Строка «Марка и гос. номер» спецтехники: как писали в прошлый раз, иначе с портала.
  String localCarText(Car c) =>
      db.getString('local_car_text:${normCar(c.number)}') ?? [carMarka(c.id), c.number].where((s) => s.isNotEmpty).join(' - ');

  static Object? _decodeJson(String? s) {
    if (s == null) return null;
    try {
      return jsonDecode(s);
    } catch (_) {
      return null;
    }
  }

  /// Растёт при каждом обновлении справочников (подписи ФИО и ТС в списках).
  int refsRevision = 0;

  void _reloadRefs() {
    refsRevision++;
    _searchKeys = Expando<String>();
    _carKeys = Expando<String>();
    drivers = [for (final j in db.refs(RefKind.drivers)) Driver(j)];
    cars = [for (final j in db.refs(RefKind.cars)) Car(j)];
    contractors = [for (final j in db.refs(RefKind.contractors)) Contractor(j)];
    driverById = {for (final d in drivers) d.id: d};
    carById = {for (final c in cars) c.id: c};
    contractorById = {for (final c in contractors) c.id: c};
    Map<int, Ref> m(RefKind k) => {for (final j in db.refs(k)) (j['id'] as int): Ref(j)};
    markas = m(RefKind.markas);
    models = m(RefKind.models);
    organizations = m(RefKind.organizations);
    customers = m(RefKind.customers);
    loadingPoints = m(RefKind.loadingPoints);
    unloadingPoints = m(RefKind.unloadingPoints);
    cargo = m(RefKind.cargo);
    seasons = m(RefKind.seasons);
    _applyRouteCodes();
  }

  /// Код маршрута из букв пунктов погрузки/разгрузки и груза (как на сайте): «ПТ-Р».
  String routeCode(RoutePreset r) =>
      routeCodeOf(loadingPoints[r.loadingPointId], unloadingPoints[r.unloadingPointId], cargo[r.cargoId]);

  /// Маршрут в реестре и приставка ПЛ — сами из кода: «ПТ-Р» и «ПТ-Р-». Без пунктов или груза — как вписаны.
  /// true — что-то поменялось.
  bool applyRouteCode(RoutePreset r) {
    final code = routeCode(r);
    if (code.isEmpty || (r.marsh == code && r.prefix == '$code-')) return false;
    r
      ..marsh = code
      ..prefix = '$code-';
    return true;
  }

  /// Справочники обновились (буква пункта могла смениться) — пересобрать коды маршрутов.
  void _applyRouteCodes() {
    var changed = false;
    for (final r in routes) {
      if (applyRouteCode(r)) changed = true;
    }
    if (changed) db.setJson('routes', [for (final x in routes) x.toJson()]);
  }

  @visibleForTesting
  void reloadRegistryForTest() => _reloadRegistry(force: true);

  /// Разобранные ПЛ по uuid вместе с текстом из базы: при перечитывании разбирается только изменившееся.
  final _regCache = <String, (String, int, String?, RegistryEntry)>{};
  int _regVersion = -1;

  /// Номер версии реестра в памяти: страницы по нему понимают, что пора пересчитать списки.
  int registryRevision = 0;
  _RegistryIndex? _index;

  /// Перечитать реестр из базы, если он там менялся. true — список в памяти обновился.
  bool _reloadRegistry({bool force = false}) {
    if (!force && db.registryVersion == _regVersion) return false;
    _regVersion = db.registryVersion;
    final seen = <String>{};
    final list = <RegistryEntry>[];
    for (final r in db.registryRows()) {
      final uuid = r['uuid'] as String;
      final raw = r['data'] as String;
      final pending = r['pending'] as int;
      final error = r['error'] as String?;
      seen.add(uuid);
      final hit = _regCache[uuid];
      RegistryEntry e;
      if (hit != null && hit.$1 == raw && hit.$2 == pending && hit.$3 == error) {
        e = hit.$4;
      } else {
        e = RegistryEntry(uuid, Map<String, dynamic>.from(jsonDecode(raw) as Map), pending: pending == 1, error: error);
        _regCache[uuid] = (raw, pending, error, e);
      }
      if (!e.deleted) list.add(e);
    }
    _regCache.removeWhere((k, _) => !seen.contains(k));
    registry = list;
    registryRevision++;
    _index = null;
    return true;
  }

  _RegistryIndex get _idx => _index ??= _RegistryIndex(registry);

  /// Строка поиска ПЛ (номер, ТТН, ФИО, ТС, подрядчик…) — считается один раз на ПЛ.
  var _searchKeys = Expando<String>();
  String searchKey(RegistryEntry e) => _searchKeys[e] ??= norm([
        e.numberPL,
        e.numberTN,
        e.marsh,
        e.comment,
        e.dispatcher,
        driverName(e.driverId),
        driverName(e.driver2Id),
        contractorName(e.contractorId),
      ].join(' '));
  var _carKeys = Expando<String>();
  String carKey(RegistryEntry e) => _carKeys[e] ??= normCar(carNumber(e.carId));

  /// Строка состояния (связь, очередь, время обмена): меняется часто, перерисовывает только шапку.
  final status = ValueNotifier<int>(0);
  void _status() => status.value++;

  // ------------------------------------------------------------ подписи для экрана

  String driverName(int? id) => id == null ? '' : (driverById[id]?.fullName ?? 'водитель №$id');
  String carNumber(int? id) => id == null ? '' : (carById[id]?.number ?? 'ТС №$id');
  String carMarka(int? carId) {
    final c = carId == null ? null : carById[carId];
    return c?.markaId == null ? '' : (markas[c!.markaId]?.name ?? '');
  }

  String contractorName(int? id) => id == null ? '' : (contractorById[id]?.title ?? 'подрядчик №$id');

  /// Подрядчик водителя: из карточки водителя, иначе — из списка водителей подрядчика.
  Contractor? contractorOfDriver(Driver d) {
    if (d.contractorId != null) return contractorById[d.contractorId];
    for (final c in contractors) {
      if (c.driverIds.contains(d.id)) return c;
    }
    return null;
  }

  Contractor? contractorOfCar(Car car) {
    for (final c in contractors) {
      if (c.carIds.contains(car.id)) return c;
    }
    return null;
  }

  List<Driver> driversOfCar(int carId) => [for (final d in drivers) if (d.carIds.contains(carId)) d];

  /// Поиск водителя по ФИО, ВУ, телефону или номеру закреплённого ТС (как в старой программе).
  List<Driver> searchDrivers(String query, {int limit = 30, bool includeRejected = false}) {
    final q = norm(query);
    if (q.isEmpty) return const [];
    final qc = normCar(query);
    final byCar = {for (final c in cars) if (normCar(c.number).contains(qc) || (c.board.isNotEmpty && normCar(c.board) == qc)) c.id};
    final out = <Driver>[];
    for (final d in drivers) {
      if (!includeRejected && d.rejected) continue;
      final hit = norm('${d.fullName} ${d.license} ${d.phone}').contains(q) || d.carIds.any(byCar.contains);
      if (hit) out.add(d);
      if (out.length >= limit) break;
    }
    return out;
  }

  /// Поиск ТС по госномеру, прицепу или бортовому номеру. Бортовой совпал целиком — такие ТС первыми.
  List<Car> searchCars(String query, {int limit = 30}) {
    final q = normCar(query);
    if (q.isEmpty) return const [];
    final board = [for (final c in cars) if (c.board.isNotEmpty && normCar(c.board) == q) c];
    final rest = [
      for (final c in cars)
        if (!board.contains(c) && (normCar('${c.number} ${c.trailer}').contains(q) || normCar(c.board).startsWith(q))) c,
    ];
    return [...board, ...rest].take(limit).toList();
  }

  /// Подрядчики по названию, ИНН, директору, телефону.
  List<Contractor> searchContractors(String query, {int limit = 30}) {
    final q = norm(query);
    if (q.isEmpty) return const [];
    return [
      for (final c in contractors)
        if (norm('${c.title} ${c.fullOrgName} ${c.inn} ${c.director} ${c.phone}').contains(q)) c,
    ].take(limit).toList();
  }

  /// Сохранить пункт погрузки, разгрузки или груз (без связи — в очередь, как водителей).
  Future<Ref> saveRef(RefKind kind, int? id, Map<String, dynamic> fields) async => Ref(await _saveRef(kind, id, fields));

  /// Сколько ПЛ в копии реестра с этим пунктом или грузом.
  int registryUsing(RefKind kind, int id) => registry.where((e) => switch (kind) {
        RefKind.loadingPoints => e.loadingPointId == id,
        RefKind.unloadingPoints => e.unloadingPointId == id,
        RefKind.cargo => e.cargoId == id,
        _ => false,
      }).length;

  /// Сезон по умолчанию: активный, в который попадает сегодняшняя дата.
  int? currentSeasonId([DateTime? now]) {
    final t = now ?? DateTime.now();
    final day = DateTime(t.year, t.month, t.day);
    Ref? best;
    for (final s in seasons.values) {
      if (!s.active) continue;
      final a = s.dateStart, b = s.dateEnd;
      if (a != null && day.isBefore(a)) continue;
      if (b != null && day.isAfter(b)) continue;
      if (best == null || (a != null && (best.dateStart == null || a.isAfter(best.dateStart!)))) best = s;
    }
    return best?.id;
  }

  // ------------------------------------------------------------ вход

  Future<void> login({required String server, String username = '', String password = '', String token = ''}) async {
    final url = server.trim().isEmpty ? defaultServer : server.trim();
    final creds = token.trim().isNotEmpty
        ? Credentials.token(token.trim())
        : Credentials.password(username.trim(), password);
    final prevUrl = api.baseUrl;
    final prevCreds = api.credentials;
    api.baseUrl = url;
    api.credentials = creds;
    try {
      final r = await api.get('users/me/');
      me = r.map;
    } catch (e) {
      api.baseUrl = prevUrl;
      api.credentials = prevCreds;
      rethrow;
    }
    final serverChanged = (db.getString('server_url') ?? defaultServer) != url;
    db.transaction(() {
      db.setString('server_url', url == defaultServer ? null : url);
      db.setString('credentials', protectSecret(jsonEncode(creds.toJson())));
      db.setJson('me', me);
      if (serverChanged) {
        db.setString('reg_cursor', null);
        db.setString('refs_at', null);
      }
    });
    needLogin = false;
    online = true;
    log.info('Вход: ${me?['username']}');
    notifyListeners();
    await refreshAll(fullRegistry: serverChanged || !sync.registryLoaded);
    start();
  }

  void logout() {
    _timer?.cancel();
    api.credentials = null;
    me = null;
    db.setString('credentials', null);
    db.setJson('me', null);
    notifyListeners();
  }

  // ------------------------------------------------------------ синхронизация

  void start() {
    if (!loggedIn) return;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 10), (_) => _tick());
    _nextRefs ??= DateTime.now().add(const Duration(minutes: 10));
    _nextUpdateCheck = DateTime.now().add(const Duration(seconds: 10));
    unawaited(_tick());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _updateRetry?.cancel();
    super.dispose();
  }

  Future<void> _tick() async {
    if (_tickBusy || !loggedIn || needLogin) return;
    _tickBusy = true;
    try {
      if (_nextUpdateCheck != null && DateTime.now().isAfter(_nextUpdateCheck!)) unawaited(checkUpdate());
      if (!sync.registryLoaded || db.getString('refs_at') == null) {
        await refreshAll(fullRegistry: !sync.registryLoaded);
        return;
      }
      await _pushAndPull();
      final idsAt = DateTime.tryParse(db.getString('reg_ids_at') ?? '');
      if (idsAt == null || DateTime.now().difference(idsAt) > const Duration(minutes: 2)) {
        await sync.reconcileIds();
        if (_reloadRegistry()) notifyListeners();
      }
      if (_nextRefs != null && DateTime.now().isAfter(_nextRefs!)) {
        _nextRefs = DateTime.now().add(const Duration(minutes: 10));
        if (await sync.pullRefs()) {
          _reloadRefs();
          notifyListeners();
        }
      }
      final fullAt = DateTime.tryParse(db.getString('reg_full_at') ?? '');
      if (fullAt == null || DateTime.now().difference(fullAt) > const Duration(hours: 24)) {
        await sync.pullRegistry(full: true);
        if (_reloadRegistry()) notifyListeners();
      }
    } on ApiError catch (e) {
      _apiFailed(e);
    } catch (e, st) {
      log.error('Синхронизация', e, st);
    } finally {
      _tickBusy = false;
    }
  }

  /// Отправить очередь и забрать изменения. Экран перерисовывается, только если что-то поменялось:
  /// пустой обмен каждые 10 секунд трогает лишь строку состояния в шапке.
  Future<void> _pushAndPull() async {
    syncing = true;
    _status();
    var changed = false;
    final wasOnline = online;
    try {
      final pushed = await sync.push();
      if (pushed.unauthorized) throw ApiError('Неверный логин или пароль.', status: 401);
      if (pushed.failed > 0) notices.value = 'Сайт не принял ${pushed.failed} ${plural(pushed.failed, 'запись', 'записи', 'записей')} — откройте «Очередь».';
      if (pushed.refs) {
        _loadRoutes(); // временный id пункта или груза в маршруте заменился настоящим
        _reloadRefs();
        changed = true;
      }
      final fresh = await sync.pullRegistry();
      if (_reloadRegistry()) changed = true;
      online = !pushed.offline;
      syncError = pushed.offline ? 'Нет связи — записи ждут в очереди' : null;
      syncedAt = DateTime.now();
      if (fresh.isNotEmpty) {
        final e = fresh.first;
        notices.value = fresh.length == 1
            ? 'Новый ПЛ ${e.numberPL}: ${driverName(e.driverId)}, ${carNumber(e.carId)}'
            : 'Новых ПЛ с сайта: ${fresh.length}';
      }
    } finally {
      syncing = false;
      if (changed || wasOnline != online) {
        notifyListeners();
      } else {
        _status();
      }
    }
  }

  void _apiFailed(ApiError e) {
    final before = (online, needLogin, loading, syncError);
    if (e.unauthorized) {
      needLogin = true;
      syncError = e.message;
    } else {
      online = false;
      syncError = e.offline ? 'Нет связи с сайтом — работа продолжается, записи ждут в очереди' : e.message;
    }
    syncing = false;
    loading = false;
    // Без связи это повторяется каждые 10 секунд — экран перерисовывается, только если состояние сменилось.
    if (before == (online, needLogin, loading, syncError)) {
      _status();
    } else {
      notifyListeners();
    }
  }

  /// Всё заново: справочники и реестр (кнопка «Обновить»).
  Future<void> refreshAll({bool fullRegistry = false}) async {
    loading = true;
    loadingText = 'Загрузка справочников…';
    notifyListeners();
    try {
      await sync.push();
      await sync.pullRefs(progress: (k) {
        loadingText = 'Загрузка справочников: ${_refTitle(k)}…';
        notifyListeners();
      });
      _reloadRefs();
      loadingText = fullRegistry ? 'Загрузка реестра ПЛ…' : 'Обновление реестра…';
      notifyListeners();
      await sync.pullRegistry(full: fullRegistry);
      if (!fullRegistry) await sync.reconcileIds();
      _reloadRegistry();
      online = true;
      syncError = null;
      syncedAt = DateTime.now();
    } on ApiError catch (e) {
      _apiFailed(e);
      rethrow;
    } finally {
      loading = false;
      loadingText = null;
      notifyListeners();
    }
  }

  static String _refTitle(String k) => const {
        'drivers': 'водители',
        'cars': 'ТС',
        'contractors': 'подрядчики',
        'markas': 'марки',
        'models': 'виды ТС',
        'organizations': 'организации',
        'customers': 'заказчики',
        'loadingPoints': 'пункты погрузки',
        'unloadingPoints': 'пункты разгрузки',
        'cargo': 'грузы',
        'seasons': 'сезоны',
      }[k] ??
      k;

  /// Отправить очередь сейчас (кнопка в окне «Очередь»).
  Future<void> syncNow() async {
    try {
      await _pushAndPull();
    } on ApiError catch (e) {
      _apiFailed(e);
    }
  }

  // ------------------------------------------------------------ сезон копии реестра

  /// Сезон, ПЛ которого держит и обновляет этот ПК (настройка «Сезон реестра»). null — все сезоны.
  int? get syncSeasonId => int.tryParse(db.getString('sync_season') ?? '');
  String get syncSeasonName => syncSeasonId == null ? 'все сезоны' : (seasons[syncSeasonId]?.name ?? 'сезон №$syncSeasonId');

  /// Выбрать сезон и загрузить реестр заново: только ПЛ этого сезона (ПЛ других сезонов уходят из копии,
  /// неотправленные остаются). Верхняя кнопка обновления и обмен каждые 10 секунд дальше берут только его.
  Future<void> setSyncSeason(int? id) async {
    db.transaction(() {
      db.setString('sync_season', id?.toString());
      db.setString('reg_cursor', null);
      db.setString('reg_full_at', null);
      db.setString('reg_ids_at', null);
    });
    sync.season = id;
    log.info('Сезон реестра: $syncSeasonName');
    notifyListeners();
    await refreshAll(fullRegistry: true);
  }

  // ------------------------------------------------------------ маршруты

  void _loadRoutes() {
    final raw = db.getJson('routes');
    routes = raw is List ? [for (final r in raw) RoutePreset.fromJson(Map<String, dynamic>.from(r as Map))] : [];
    if (routes.isEmpty) {
      routes = [RoutePreset(key: _uuid.v4(), name: 'Основной маршрут')];
    }
  }

  String get currentRouteKey => db.getString('route') ?? routes.first.key;
  RoutePreset get currentRoute =>
      routes.firstWhere((r) => r.key == currentRouteKey, orElse: () => routes.first);

  void selectRoute(String key) {
    db.setString('route', key);
    notifyListeners();
  }

  void saveRoute(RoutePreset r) {
    applyRouteCode(r);
    final i = routes.indexWhere((x) => x.key == r.key);
    if (i >= 0) {
      routes[i] = r;
    } else {
      routes.add(r);
    }
    db.setJson('routes', [for (final x in routes) x.toJson()]);
    notifyListeners();
  }

  RoutePreset newRoute() => RoutePreset(key: _uuid.v4(), name: 'Новый маршрут', color: routes.length % 6);

  void deleteRoute(String key) {
    if (routes.length <= 1) return;
    routes.removeWhere((r) => r.key == key);
    db.setJson('routes', [for (final x in routes) x.toJson()]);
    if (currentRouteKey == key) db.setString('route', null);
    notifyListeners();
  }

  /// Тексты маршрута для бланка (из справочников сайта).
  String routeOrganization(RoutePreset r) => organizations[r.organizationId]?.fullText ?? '';
  String routeCustomer(RoutePreset r) => customers[r.customerId]?.name ?? '';
  String routeLoading(RoutePreset r) => loadingPoints[r.loadingPointId]?.name ?? '';
  String routeUnloading(RoutePreset r) => unloadingPoints[r.unloadingPointId]?.name ?? '';
  String routeCargo(RoutePreset r) => cargo[r.cargoId]?.name ?? '';

  // ------------------------------------------------------------ настройки

  /// Диспетчер на смене — просто ФИО текстом (не сотрудник сайта). Пишется в каждый выданный ПЛ и на бланк.
  String get dispatcher => db.getString('dispatcher') ?? '';
  set dispatcher(String v) {
    final name = v.trim().replaceAll(RegExp(r'\s+'), ' ');
    db.transaction(() {
      db.setString('dispatcher', name.isEmpty ? null : name);
      if (name.isNotEmpty) {
        final recent = _savedDispatchers()..removeWhere((n) => norm(n) == norm(name));
        db.setJson('dispatchers', [name, ...recent].take(15).toList());
        db.setJson('dispatchers_hidden', (_hiddenDispatchers..remove(norm(name))).toList());
      }
    });
    if (name.isNotEmpty) log.info('Диспетчер на смене: $name');
    notifyListeners();
  }

  List<String> _savedDispatchers() {
    final raw = db.getJson('dispatchers');
    return raw is List ? [for (final n in raw) if ('$n'.trim().isNotEmpty) '$n'.trim()] : <String>[];
  }

  /// Диспетчеры для быстрой смены: выбранные на этом ПК, затем встречающиеся в реестре (сначала недавние).
  List<String> get dispatcherNames {
    final out = <String>[];
    final seen = <String>{};
    void add(String n) {
      if (n.isNotEmpty && !_hiddenDispatchers.contains(norm(n)) && seen.add(norm(n))) out.add(n);
    }

    _savedDispatchers().forEach(add);
    _idx.dispatchers.forEach(add);
    return out;
  }

  Set<String> get _hiddenDispatchers {
    final raw = db.getJson('dispatchers_hidden');
    return raw is List ? {for (final n in raw) '$n'} : <String>{};
  }

  /// Убрать фамилию из списка быстрой смены (в уже выданных ПЛ она остаётся).
  void forgetDispatcher(String name) {
    db.transaction(() {
      db.setJson('dispatchers', _savedDispatchers()..removeWhere((n) => norm(n) == norm(name)));
      db.setJson('dispatchers_hidden', {..._hiddenDispatchers, norm(name)}.toList());
    });
    notifyListeners();
  }

  /// Папка, куда сохраняются заполненные путевые листы.
  Future<String> outputDir() async {
    final custom = db.getString('output_dir');
    if (custom != null && custom.isNotEmpty) return custom;
    final docs = await getApplicationDocumentsDirectory();
    return '${docs.path}${Platform.pathSeparator}Путевые листы';
  }

  void setOutputDir(String v) {
    db.setString('output_dir', v.trim().isEmpty ? null : v.trim());
    notifyListeners();
  }

  String? get templatePath => db.getString('template_path');
  void setTemplatePath(String? v) {
    db.setString('template_path', v == null || v.trim().isEmpty ? null : v.trim());
    notifyListeners();
  }

  bool get openAfterCreate => db.getString('open_after_create') != '0';
  set openAfterCreate(bool v) {
    db.setString('open_after_create', v ? null : '0');
    notifyListeners();
  }

  void setUiScale(double v) {
    uiScale = v.clamp(0.8, 1.6);
    db.setString('ui_scale', '$uiScale');
    notifyListeners();
  }

  void setServerUrl(String url) {
    api.baseUrl = url.trim().isEmpty ? defaultServer : url.trim();
    db.setString('server_url', api.baseUrl == defaultServer ? null : api.baseUrl);
    notifyListeners();
  }

  Future<List<int>> templateBytes() async {
    final p = templatePath;
    if (p != null) {
      final f = File(p);
      if (!f.existsSync()) throw WaybillError('Шаблон не найден: $p');
      return f.readAsBytes();
    }
    final data = await rootBundle.load('assets/shablon.xlsx');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  // ------------------------------------------------------------ путевые листы

  /// Сезон ПЛ маршрута: выбранный в маршруте, иначе текущий по датам.
  int? routeSeasonId(RoutePreset r, [DateTime? at]) => r.seasonId ?? currentSeasonId(at);

  /// Следующий номер ПЛ маршрута: наибольший номер с его приставкой в сезоне маршрута + 1
  /// (по копии реестра, включая неотправленные). Новый сезон — снова с 1.
  int nextNumber(RoutePreset r, [DateTime? at]) {
    final season = routeSeasonId(r, at);
    return _idx.next.putIfAbsent('${r.prefix}\u0000$season',
        () => nextPlNumber([for (final e in registry) if (season == null || e.seasonId == season) e.numberPL], r.prefix));
  }

  /// ПЛ с таким номером уже есть в реестре (в этом сезоне, если он указан: номера каждый сезон с 1).
  /// Номер есть в нескольких сезонах — самый новый ПЛ.
  RegistryEntry? findByNumber(String number, {int? seasonId}) {
    final n = norm(number);
    if (n.isEmpty) return null;
    for (final e in _idx.byNumber[n] ?? const <RegistryEntry>[]) {
      if (seasonId == null || e.seasonId == seasonId) return e;
    }
    return null;
  }

  /// Маршрут ПЛ — по приставке номера, затем по пунктам погрузки и разгрузки, иначе выбранный сейчас.
  /// Нужен для приставки ТТН при приёме.
  RoutePreset routeOf(RegistryEntry e) =>
      routes.where((r) => r.matches(e)).firstOrNull ??
      routes
          .where((r) =>
              r.loadingPointId != null &&
              r.loadingPointId == e.loadingPointId &&
              r.unloadingPointId == e.unloadingPointId &&
              (r.cargoId == null || r.cargoId == e.cargoId))
          .firstOrNull ??
      currentRoute;

  /// Найти ПЛ для приёма: точный номер, затем номер с приставкой текущего маршрута, затем по числу.
  RegistryEntry? findForAcceptance(String input) {
    final s = input.trim();
    if (s.isEmpty) return null;
    return findByNumber(s) ??
        findByNumber('${currentRoute.prefix}$s') ??
        (() {
          final v = int.tryParse(s);
          if (v == null) return null;
          return _idx.byTail[v]?.firstOrNull;
        })();
  }

  /// История ТС: все его ПЛ, новые сверху (правая колонка на вкладке «Путевой лист»).
  List<RegistryEntry> carHistory(int carId) => _idx.byCar[carId] ?? const [];

  /// Свежая версия ПЛ по uuid (карточка и приём держат ПЛ, пока он меняется в фоне).
  RegistryEntry? entryByUuid(String uuid) => _idx.byUuid[uuid];

  /// Все ПЛ водителя (первым или вторым) и подрядчика, новые сверху.
  List<RegistryEntry> driverHistory(int driverId) => _idx.byDriver[driverId] ?? const [];
  List<RegistryEntry> contractorHistory(int contractorId) => _idx.byContractor[contractorId] ?? const [];

  /// Создать ПЛ: запись в реестр (сразу в базу ПК и в очередь на сайт) и бланк Excel.
  /// Возвращает путь к файлу бланка.
  Future<String> createWaybill(WaybillDraft d) async {
    final number = d.numberPl.trim();
    if (number.isEmpty) throw StateError('Укажите номер ПЛ.');
    final now = DateTime.now();
    final issued = DateTime(d.dateFrom.year, d.dateFrom.month, d.dateFrom.day, now.hour, now.minute, now.second);
    final uuid = _uuid.v4();
    final r = d.route;
    final season = routeSeasonId(r, issued);
    final code = routeCode(r);
    final marsh = code.isNotEmpty ? code : d.marsh.trim();
    if (findByNumber(number, seasonId: season) != null) {
      throw StateError('ПЛ $number уже есть в реестре${season == null ? '' : ' в сезоне «${seasons[season]?.name ?? season}»'}.');
    }
    final body = <String, dynamic>{
      'client_uuid': uuid,
      'numberPL': number,
      'dataPOPL': apiDateTime(issued),
      'driver': d.driver.id,
      'driver2': d.driver2?.id,
      'number': d.car?.id,
      'pod': d.contractor?.id,
      // Маршрут в реестре — код из букв пунктов и груза (сайт составляет так же), иначе как вписан.
      'marsh': marsh.isEmpty ? null : marsh,
      'organization': r.organizationId,
      'customer': r.customerId,
      'loading_point': r.loadingPointId,
      'unloading_point': r.unloadingPointId,
      'gruz': r.cargoId,
      'season': season,
      'distance': decimalForApi(d.distance, maxDecimals: 2),
      'dispatcher': d.dispatcher.trim().isEmpty ? null : d.dispatcher.trim(),
      if (me?['id'] is int) 'created_by': me!['id'],
    }..removeWhere((k, v) => v == null);

    // Сначала бланк: если шаблон не открылся, ПЛ в реестр не попадёт.
    final bytes = fillWaybill(
      await templateBytes(),
      WaybillForm(
        numberPl: number,
        dateFrom: date(d.dateFrom),
        dateTo: date(d.dateTo),
        organization: d.organization,
        customer: d.customer,
        loadingPlace: d.loadingPlace,
        unloadingPlace: d.unloadingPlace,
        cargo: d.cargo,
        distance: d.distance,
        dispatcher: d.dispatcher,
        brand: d.car == null ? '' : carMarka(d.car!.id),
        numberCar: d.car?.number ?? '',
        driverName: titleCase(d.driver.fullName),
        driverLicense: d.driver.license,
        snils: d.driver.snils,
        secondDriverName: d.driver2 == null ? '' : titleCase(d.driver2!.fullName),
        secondDriverLicense: d.driver2?.license ?? '',
        secondSnils: d.driver2?.snils ?? '',
      ),
    );
    final dir = Directory(await outputDir());
    await dir.create(recursive: true);
    final file = File('${dir.path}${Platform.pathSeparator}${waybillFileName(number, date(d.dateFrom))}');
    await file.writeAsBytes(bytes, flush: true);

    db.transaction(() {
      db.putLocalRegistry(uuid, {...body, 'id': null}, pending: true);
      db.addOutbox('registry_create', uuid, body);
      db.setJson('print_$uuid', {
        'organization': d.organization,
        'customer': d.customer,
        'loading': d.loadingPlace,
        'unloading': d.unloadingPlace,
        'cargo': d.cargo,
        'distance': d.distance,
        'dispatcher': d.dispatcher,
        'date_to': date(d.dateTo),
      });
    });
    log.info('ПЛ $number создан (${d.driver.fullName})');
    _reloadRegistry();
    notifyListeners();
    unawaited(syncNow());
    if (openAfterCreate) unawaited(openFile(file.path).catchError((_) {}));
    return file.path;
  }

  /// Бланк уже выданного ПЛ (повторная печать). Данные маршрута — как при выдаче на этом ПК,
  /// иначе из справочников сайта.
  Future<String> reprint(RegistryEntry e) async {
    final saved = db.getJson('print_${e.uuid}');
    final p = saved is Map ? Map<String, dynamic>.from(saved) : <String, dynamic>{};
    final issued = e.issuedAt ?? DateTime.now();
    String pick(String key, String fallback) => '${p[key] ?? ''}'.isNotEmpty ? '${p[key]}' : fallback;
    final d1 = e.driverId == null ? null : driverById[e.driverId];
    final d2 = e.driver2Id == null ? null : driverById[e.driver2Id];
    final bytes = fillWaybill(
      await templateBytes(),
      WaybillForm(
        numberPl: e.numberPL,
        dateFrom: date(issued),
        dateTo: pick('date_to', date(issued.add(Duration(days: currentRoute.validityDays)))),
        organization: pick('organization', organizations[e.organizationId]?.fullText ?? ''),
        customer: pick('customer', customers[e.customerId]?.name ?? ''),
        loadingPlace: pick('loading', loadingPoints[e.loadingPointId]?.name ?? ''),
        unloadingPlace: pick('unloading', unloadingPoints[e.unloadingPointId]?.name ?? ''),
        cargo: pick('cargo', cargo[e.cargoId]?.name ?? ''),
        distance: pick('distance', num2text(e.distance)),
        dispatcher: pick('dispatcher', e.dispatcher.isNotEmpty ? e.dispatcher : dispatcher),
        brand: carMarka(e.carId),
        numberCar: carNumber(e.carId),
        driverName: titleCase(d1?.fullName ?? ''),
        driverLicense: d1?.license ?? '',
        snils: d1?.snils ?? '',
        secondDriverName: titleCase(d2?.fullName ?? ''),
        secondDriverLicense: d2?.license ?? '',
        secondSnils: d2?.snils ?? '',
      ),
    );
    final dir = Directory(await outputDir());
    await dir.create(recursive: true);
    final file = File('${dir.path}${Platform.pathSeparator}${waybillFileName(e.numberPL, date(issued))}');
    await file.writeAsBytes(bytes, flush: true);
    await openFile(file.path);
    return file.path;
  }

  /// Приём ПЛ или правка уже сданного: изменения сразу в базе ПК и в очереди на сайт.
  void accept(RegistryEntry e, Acceptance a) {
    final patch = <String, dynamic>{
      'numberTN': a.numberTN.trim().isEmpty ? null : a.numberTN.trim(),
      'loading_time': a.loadingDate == null ? null : apiDateTime(a.loadingDate!),
      'unloading_time': a.unloadingDate == null ? null : apiDateTime(a.unloadingDate!),
      'tonn': a.tonn,
      'comment': a.comment.trim().isEmpty ? null : a.comment.trim(),
      if (a.returnedAt != null) 'dataSDPL': apiDateTime(a.returnedAt!),
    };
    editRegistry(e, patch);
    log.info('ПЛ ${e.numberPL} принят');
  }

  /// Изменить поля ПЛ (приём, исправление водителя/ТС/номера).
  void editRegistry(RegistryEntry e, Map<String, dynamic> patch) {
    if (patch.isEmpty) return;
    db.transaction(() {
      final current = db.registryByUuid(e.uuid) ?? e;
      db.putLocalRegistry(e.uuid, {...current.data, ...patch}, pending: true);
      final queued = db.outboxFor(e.uuid);
      final last = queued.lastOrNull;
      if (last != null && last.op == 'registry_create' && queued.length == 1) {
        // ПЛ ещё не создан на сайте — правка вливается в само создание (и снимает прошлую ошибку).
        db.outboxUpdate(last.seq, {...last.body, ...patch}..removeWhere((k, v) => v == null));
        db.setRegistryState(e.uuid, pending: true);
      } else if (last != null && last.op == 'registry_patch') {
        // Неотправленная правка того же ПЛ — объединяем, чтобы не копить очередь.
        db.outboxUpdate(last.seq, {...last.body, ...patch});
        db.setRegistryState(e.uuid, pending: true);
      } else {
        db.addOutbox('registry_patch', e.uuid, patch);
      }
    });
    _reloadRegistry();
    notifyListeners();
    unawaited(syncNow());
  }

  /// Удалить ПЛ: сразу из копии на ПК, на сайте — из очереди (без связи — когда появится).
  /// ПЛ, ещё не отправленный на сайт, просто убирается вместе со своей очередью.
  void deleteRegistry(RegistryEntry e) {
    db.transaction(() {
      final current = db.registryByUuid(e.uuid) ?? e;
      final queued = db.outboxFor(e.uuid);
      if (current.id == null && queued.any((o) => o.op == 'registry_create')) {
        for (final o in queued) {
          db.outboxDone(o.seq);
        }
        db.deleteRegistry(e.uuid);
        return;
      }
      for (final o in queued) {
        if (o.op == 'registry_patch' || o.op == 'registry_delete') db.outboxDone(o.seq);
      }
      db.putLocalRegistry(e.uuid, {...current.data, '_deleted': true}, pending: true);
      db.addOutbox('registry_delete', e.uuid, {'id': current.id, 'number': current.numberPL});
    });
    log.info('ПЛ ${e.numberPL} удалён');
    _reloadRegistry();
    notifyListeners();
    unawaited(syncNow());
  }

  /// Отправить сданные ПЛ в город пачкой (или снять отметку — cancel): сразу в базе ПК,
  /// на сайт — одним запросом из очереди. У каждого ПЛ в «Отправке» дописывается строка истории.
  /// Возвращает, сколько ПЛ отмечено (не сданные и уже отправленные пропускаются).
  int sendToCity(Iterable<RegistryEntry> list, {String comment = '', bool cancel = false}) {
    final picked = [
      for (final e in list)
        if (cancel ? e.sent : (e.returned && !e.sent)) db.registryByUuid(e.uuid) ?? e,
    ];
    if (picked.isEmpty) return 0;
    final now = DateTime.now();
    final at = DateTime(now.year, now.month, now.day, now.hour, now.minute, now.second);
    final line = sendToCityLine(at, dispatcher: dispatcher, comment: comment, cancel: cancel);
    db.transaction(() {
      for (final e in picked) {
        final info = e.dispatchInfo;
        db.putLocalRegistry(
            e.uuid,
            {
              ...e.data,
              'sent_to_city_at': cancel ? null : apiDateTime(at),
              'dispatch_info': info.isEmpty ? line : '$info\n$line',
            },
            pending: true);
      }
      db.addOutbox('registry_send_city', 'batch:${_uuid.v4()}', {
        'uuids': [for (final e in picked) e.uuid],
        'comment': comment.trim(),
        'dispatcher': dispatcher,
        'sent_at': apiDateTime(at),
        if (cancel) 'cancel': true,
      });
    });
    log.info('${cancel ? 'Снята отправка' : 'Отправлены в город'}: ${picked.map((e) => e.numberPL).join(', ')}');
    _reloadRegistry();
    notifyListeners();
    unawaited(syncNow());
    return picked.length;
  }

  // ------------------------------------------------------------ очередь

  List<OutboxItem> get outbox => db.outbox();

  void retryOutbox(OutboxItem item) {
    db.transaction(() {
      db.outboxRetry(item.seq);
      if (item.op.startsWith('ref_')) return;
      for (final ref in item.registryRefs) {
        db.setRegistryState(ref, pending: true);
      }
      final local = item.op == 'registry_delete' ? db.registryByUuid(item.ref) : null;
      if (local != null) db.putLocalRegistry(item.ref, {...local.data, '_deleted': true}, pending: true);
    });
    _reloadRegistry();
    notifyListeners();
    unawaited(syncNow());
  }

  /// Отменить неотправленную запись. Для нового ПЛ — убрать его и из копии реестра.
  void cancelOutbox(OutboxItem item) {
    db.transaction(() {
      db.outboxDone(item.seq);
      if (item.op == 'registry_create') {
        for (final rest in db.outboxFor(item.ref)) {
          db.outboxDone(rest.seq);
        }
        db.deleteRegistry(item.ref);
      } else if (item.op == 'registry_delete') {
        // Удаление отменено — ПЛ снова в реестре.
        final local = db.registryByUuid(item.ref);
        if (local != null) {
          db.putLocalRegistry(item.ref, {...local.data}..remove('_deleted'),
              pending: db.outboxFor(item.ref).isNotEmpty);
        }
      } else if (item.op == 'ref_create' || item.op == 'ref_patch') {
        final kind = RefKind.values.byName('${item.body['kind']}');
        final id = int.parse(item.ref.split(':').last);
        for (final rest in db.outboxFor(item.ref)) {
          db.outboxDone(rest.seq);
        }
        if (item.op == 'ref_create') {
          db.deleteRef(kind, id);
        } else {
          final j = db.ref(kind, id);
          if (j != null) db.putRef(kind, {...j}..remove('_pending'));
          _nextRefs = DateTime.now(); // вернуть данные сайта при следующем обновлении
        }
      } else if (item.op == 'registry_send_city') {
        // Отправка пачкой отменена — отметки вернутся с сайта при сверке.
        for (final ref in item.registryRefs) {
          if (db.outboxFor(ref).isEmpty) db.setRegistryState(ref, pending: false);
        }
        db.setString('reg_full_at', null);
        db.setString('reg_cursor', null);
      } else if (db.outboxFor(item.ref).isEmpty) {
        db.setRegistryState(item.ref, pending: false);
        // Правка отменена — при следующей сверке вернутся данные сайта.
        db.setString('reg_full_at', null);
      }
    });
    _reloadRefs();
    _reloadRegistry();
    notifyListeners();
  }

  // ------------------------------------------------------------ водители, ТС, подрядчики

  Future<Driver> saveDriver(int? id, Map<String, dynamic> fields) async => Driver(await _saveRef(RefKind.drivers, id, fields));
  Future<Car> saveCar(int? id, Map<String, dynamic> fields) async => Car(await _saveRef(RefKind.cars, id, fields));
  Future<Contractor> saveContractor(int? id, Map<String, dynamic> fields) async =>
      Contractor(await _saveRef(RefKind.contractors, id, fields));

  /// Сохранить водителя, ТС или подрядчика. Есть связь — сразу на сайте (сайт проверит данные и ответит
  /// ошибкой здесь же). Нет связи — запись меняется на ПК и встаёт в очередь; новая получает временный
  /// номер, который заменится настоящим, когда сайт её создаст.
  Future<Map<String, dynamic>> _saveRef(RefKind kind, int? id, Map<String, dynamic> fields) async {
    final key = id == null ? null : '${kind.name}:$id';
    final waiting = key != null && db.outboxFor(key).isNotEmpty;
    if (!waiting && !SyncService.hasTempIds(fields) && (id == null || id > 0)) {
      try {
        final r = id == null ? await api.post(kind.path, fields) : await api.patch('${kind.path}$id/', fields);
        db.putRef(kind, r.map);
        _reloadRefs();
        notifyListeners();
        log.info('${kind.name} ${id == null ? 'добавлен' : 'изменён'} на сайте: ${r.map['id']}');
        return r.map;
      } on ApiError catch (e) {
        if (!e.offline) rethrow;
        online = false;
        syncError = 'Нет связи с сайтом — работа продолжается, записи ждут в очереди';
      }
    }
    final saved = db.transaction(() {
      if (id == null) {
        final temp = db.nextTempId();
        final local = {...fields, 'id': temp, '_pending': true};
        db.putRef(kind, local);
        db.addOutbox('ref_create', '${kind.name}:$temp', {'kind': kind.name, 'fields': fields});
        return local;
      }
      final local = {...?db.ref(kind, id), ...fields, 'id': id, '_pending': true};
      db.putRef(kind, local);
      final last = db.outboxFor(key!).lastOrNull;
      if (last != null && last.status != 'error' && (last.op == 'ref_create' || last.op == 'ref_patch')) {
        db.outboxUpdate(last.seq, {...last.body, 'fields': {...(last.body['fields'] as Map), ...fields}});
      } else {
        db.addOutbox('ref_patch', key, {'kind': kind.name, 'id': id, 'fields': fields});
      }
      return local;
    });
    log.info('${kind.name} ${id == null ? 'добавлен' : 'изменён'} без связи — ждёт отправки');
    _reloadRefs();
    notifyListeners();
    return saved;
  }

  // ------------------------------------------------------------ отчёт

  /// Сезон отчёта: текущий по датам, иначе тот, что держит этот ПК.
  int? get reportSeasonId => currentSeasonId() ?? syncSeasonId;

  /// Отчёт на сейчас ([day] — сегодня) или за прошедший день целиком.
  OreReport oreReport({required DateTime day, int? seasonId, DateTime? now}) {
    final t = now ?? DateTime.now();
    final past = DateTime(day.year, day.month, day.day).isBefore(DateTime(t.year, t.month, t.day));
    return buildOreReport(
      registry,
      at: past ? DateTime(day.year, day.month, day.day, 23, 59, 59) : t,
      wholeDay: past,
      seasonId: seasonId,
      season: seasons[seasonId]?.name ?? '',
      loadingPoints: loadingPoints,
      unloadingPoints: unloadingPoints,
      cargo: cargo,
    );
  }

  // ------------------------------------------------------------ обновление программы

  late final updater = Updater(
    client: http_,
    downloadDir: Directory('${dataDir.path}${Platform.pathSeparator}updates'),
  );

  UpdateInfo? update;
  String? updateError;
  bool updateChecking = false;
  bool updateInstalling = false;
  double? updateProgress;
  DateTime? updateCheckedAt;
  DateTime? _nextUpdateCheck;

  bool get updateRequired => update?.requiredFor(appVersion) ?? false;

  String get updateUrl => db.getString('update_url') ?? defaultUpdateUrl;
  String get defaultUpdateUrl => '${serverUrl.trim().replaceAll(RegExp(r'/+$'), '')}/downloads/post/latest.json';

  void setUpdateUrl(String url) {
    final v = url.trim();
    db.setString('update_url', v.isEmpty || v == defaultUpdateUrl ? null : v);
    update = null;
    notifyListeners();
    unawaited(checkUpdate());
  }

  /// Проверка раз в 6 часов (при ошибке — через 30 минут).
  Future<void> checkUpdate() async {
    if (updateChecking || updateInstalling) return;
    updateChecking = true;
    notifyListeners();
    var retry = const Duration(hours: 6);
    try {
      final found = await updater.check(Uri.parse(updateUrl), appVersion);
      if (found != null && found.version != update?.version) {
        log.info('Доступно обновление ${found.version}${found.requiredFor(appVersion) ? ' (обязательное)' : ''}');
      }
      update = found;
      updateError = null;
      if (found != null) unawaited(downloadUpdate());
    } on UpdateError catch (e) {
      updateError = e.message;
      retry = const Duration(minutes: 30);
    } catch (e) {
      log.error('Проверка обновлений', e);
      updateError = 'Не удалось проверить обновления';
      retry = const Duration(minutes: 30);
    } finally {
      updateChecking = false;
      updateCheckedAt = DateTime.now();
      _nextUpdateCheck = DateTime.now().add(retry);
      notifyListeners();
    }
  }

  /// Установщик новой версии скачан и проверен — можно ставить.
  File? updateFile;
  bool updateDownloading = false;
  int updateGot = 0;
  Timer? _updateRetry;
  int _updateFails = 0;

  bool get updateReady => updateFile != null;

  /// Скачать обновление в фоне: работать можно как обычно. Обрыв связи — пауза и продолжение с того же
  /// места (повторы через 15 с, 30 с … до 5 минут), пока программа открыта.
  Future<void> downloadUpdate() async {
    final u = update;
    if (u == null || updateDownloading || updateInstalling) return;
    if (updateFile != null && updateFile!.path == updater.fileFor(u).path) return;
    _updateRetry?.cancel();
    updateDownloading = true;
    updateError = null;
    updateGot = await updater.downloaded(u);
    updateProgress = u.size == 0 ? 0 : updateGot / u.size;
    notifyListeners();
    try {
      final file = await updater.download(u, progress: (got, total) {
        final p = total == 0 ? 0.0 : got / total;
        updateGot = got;
        if (p - (updateProgress ?? 0) >= 0.005 || got == total) {
          updateProgress = p;
          notifyListeners();
        }
      });
      if (update?.version == u.version) {
        updateFile = file;
        updateProgress = 1;
        _updateFails = 0;
        log.info('Обновление ${u.version} скачано');
      }
    } on UpdateError catch (e) {
      updateError = e.message;
      _scheduleUpdateRetry();
    } catch (e) {
      log.error('Загрузка обновления', e);
      updateError = 'Загрузка обновления прервалась — продолжится сама';
      _scheduleUpdateRetry();
    } finally {
      updateDownloading = false;
      notifyListeners();
    }
  }

  void _scheduleUpdateRetry() {
    _updateFails++;
    final seconds = [15, 30, 60, 120, 300][_updateFails.clamp(1, 5) - 1];
    _updateRetry?.cancel();
    _updateRetry = Timer(Duration(seconds: seconds), () => unawaited(downloadUpdate()));
  }

  /// Поставить скачанное обновление: отправить очередь, запустить тихую установку и закрыть программу —
  /// через минуту она откроется новой версией. Ещё не скачано — начать (или продолжить) загрузку.
  Future<void> installUpdate() async {
    final u = update;
    if (u == null || updateInstalling) return;
    final file = updateFile;
    if (file == null) {
      _updateFails = 0;
      await downloadUpdate();
      return;
    }
    updateInstalling = true;
    updateError = null;
    notifyListeners();
    try {
      try {
        await sync.push();
      } catch (_) {
        // Очередь хранится в базе и уйдёт после обновления.
      }
      final sep = Platform.pathSeparator;
      await updater.install(file, logPath: '${dataDir.path}${sep}logs${sep}update.log');
      log.info('Установка обновления ${u.version}');
      db.close();
      exit(0);
    } on UpdateError catch (e) {
      updateError = e.message;
    } catch (e) {
      log.error('Обновление', e);
      updateError = 'Не удалось установить обновление';
    }
    updateInstalling = false;
    notifyListeners();
  }
}

/// Указатели по копии реестра: строятся один раз после изменения реестра, а не на каждой перерисовке.
class _RegistryIndex {
  _RegistryIndex(List<RegistryEntry> list) {
    final seenDispatchers = <String>{};
    for (final e in list) {
      byUuid[e.uuid] = e;
      if (e.carId != null) (byCar[e.carId!] ??= []).add(e);
      if (e.driverId != null) (byDriver[e.driverId!] ??= []).add(e);
      if (e.driver2Id != null && e.driver2Id != e.driverId) (byDriver[e.driver2Id!] ??= []).add(e);
      if (e.contractorId != null) (byContractor[e.contractorId!] ??= []).add(e);
      (byNumber[norm(e.numberPL)] ??= []).add(e);
      final m = _tail.firstMatch(e.numberPL);
      if (m != null) (byTail[int.parse(m.group(1)!)] ??= []).add(e);
      if (e.dispatcher.isNotEmpty && seenDispatchers.add(norm(e.dispatcher))) dispatchers.add(e.dispatcher);
    }
  }

  static final _tail = RegExp(r'(\d+)\s*$');
  final byUuid = <String, RegistryEntry>{};
  final byCar = <int, List<RegistryEntry>>{};
  final byDriver = <int, List<RegistryEntry>>{};
  final byContractor = <int, List<RegistryEntry>>{};
  final byNumber = <String, List<RegistryEntry>>{};
  final byTail = <int, List<RegistryEntry>>{};
  final dispatchers = <String>[];

  /// Следующий номер по приставке и сезону.
  final next = <String, int>{};
}
