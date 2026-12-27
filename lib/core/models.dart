import 'format.dart';

int? _id(Object? v) => v is int ? v : (v is num ? v.toInt() : int.tryParse('${v ?? ''}'));
String _s(Object? v) => v == null ? '' : '$v';
List<int> _ids(Object? v) => [for (final x in (v is List ? v : const [])) ?_id(x)];

/// Водитель (vod.Driver с сайта).
class Driver {
  Driver(this.data);
  final Map<String, dynamic> data;

  int get id => _id(data['id'])!;
  String get fullName => _s(data['full_name']).trim();
  String get license => _s(data['driver_license']).trim();
  String get snils => _s(data['snils']).trim();
  int? get contractorId => _id(data['contractor']);
  List<int> get carIds => _ids(data['cars']);
  String get phone => _s(data['phone_1']).trim();
  String get status => _s(data['status']);
  bool get rejected => status == 'rejected';
  String get statusText => const {
        'draft': 'Черновик',
        'pending': 'На рассмотрении',
        'approved': 'Одобрен',
        'rejected': 'Отклонён',
      }[status] ??
      status;
}

/// Транспортное средство (car.Car).
class Car {
  Car(this.data);
  final Map<String, dynamic> data;

  int get id => _id(data['id'])!;
  String get number => _s(data['number']).trim();
  int? get markaId => _id(data['marka']);
  int? get modelId => _id(data['model']);
  String get trailer => _s(data['number_pr']).trim();
  String get vin => _s(data['vin_number']).trim();
  String get status => _s(data['status']);

  /// Бортовой номер (на борту машины, например 15). Пусто — не задан.
  String get board => _s(data['board_number']).trim();

  /// «Н505НО14 (борт 15)» — для списков и подсказок.
  String get title => board.isEmpty ? number : '$number (борт $board)';
}

/// Подрядчик (pod.Podryad).
class Contractor {
  Contractor(this.data);
  final Map<String, dynamic> data;

  int get id => _id(data['id'])!;
  String get name => _s(data['org_name']).trim();
  String get fullOrgName => _s(data['full_org_name']).trim();
  String get director => _s(data['full_name']).trim();
  String get inn => _s(data['inn']).trim();
  String get ogrn => _s(data['ogrn']).trim();
  String get phone => _s(data['phone1']).trim();
  String get type => _s(data['contractor_type']);
  List<int> get driverIds => _ids(data['drivers']);
  List<int> get carIds => _ids(data['cars']);
  String get status => _s(data['status']);
  bool get rejected => status.toUpperCase() == 'REJECTED';
  String get title => name.isNotEmpty ? name : (fullOrgName.isNotEmpty ? fullOrgName : 'Подрядчик №$id');
}

/// Простые справочники: организации, заказчики, пункты погрузки/разгрузки, грузы, сезоны, марки, виды ТС.
class Ref {
  Ref(this.data);
  final Map<String, dynamic> data;

  int get id => _id(data['id'])!;
  String get name => _s(data['name']).trim();
  String get details => _s(data['details']).trim();
  String get shortName => _s(data['short_name']).trim();
  DateTime? get dateStart => parseTime(data['date_start']);
  DateTime? get dateEnd => parseTime(data['date_end']);
  bool get active => data['is_active'] != false;

  /// Название с реквизитами — для поля «Организация» в шаблоне.
  String get fullText => details.isNotEmpty ? details : name;
}

/// Виды справочников и адреса API.
enum RefKind {
  drivers('drivers/'),
  cars('cars/'),
  contractors('podryads/'),
  markas('car-markas/'),
  models('car-models/'),
  organizations('organizations/'),
  customers('customers/'),
  loadingPoints('loading-points/'),
  unloadingPoints('unloading-points/'),
  cargo('gruzes/'),
  seasons('seasons/');

  const RefKind(this.path);
  final String path;

  /// Как назвать запись в списке и по чему искать.
  String nameOf(Map<String, dynamic> j) => switch (this) {
        RefKind.drivers => _s(j['full_name']),
        RefKind.cars => _s(j['number']),
        RefKind.contractors => _s(j['org_name']).isNotEmpty ? _s(j['org_name']) : _s(j['full_org_name']),
        _ => _s(j['name']),
      };

  String searchOf(Map<String, dynamic> j) => switch (this) {
        RefKind.drivers => norm('${j['full_name']} ${j['driver_license']} ${j['phone_1']}'),
        RefKind.cars => normCar('${j['number']} ${j['number_pr'] ?? ''} ${j['board_number'] ?? ''}'),
        RefKind.contractors =>
          norm('${j['org_name']} ${j['full_org_name']} ${j['full_name']} ${j['inn']} ${j['phone1']}'),
        _ => norm('${j['name']} ${j['short_name'] ?? ''}'),
      };
}

/// Запись реестра = путевой лист (reestr.Registry).
class RegistryEntry {
  RegistryEntry(this.uuid, this.data, {this.pending = false, this.error});

  /// Ключ записи в программе: client_uuid, а для ПЛ, созданных на сайте без него, — «id:123».
  final String uuid;
  final Map<String, dynamic> data;

  /// Есть неотправленные изменения (создание или приём ПЛ ждут связи).
  final bool pending;
  final String? error;

  /// Удалён диспетчером, удаление ещё не дошло до сайта — в списках не показывается.
  bool get deleted => data['_deleted'] == true;

  int? get id => _id(data['id']);
  String get numberPL => _s(data['numberPL']).trim();
  DateTime? get issuedAt => parseTime(data['dataPOPL']);
  DateTime? get returnedAt => parseTime(data['dataSDPL']);
  bool get returned => returnedAt != null;
  int? get driverId => _id(data['driver']);
  int? get driver2Id => _id(data['driver2']);
  int? get contractorId => _id(data['pod']);
  int? get carId => _id(data['number']);
  String get marsh => _s(data['marsh']).trim();

  /// Отправлен в город (диспетчер отправил сданный ПЛ пачкой).
  DateTime? get sentAt => parseTime(data['sent_to_city_at']);
  bool get sent => sentAt != null;

  /// «Отправка»: история строками — сдал водитель, отправлен в город, отмена.
  String get dispatchInfo => _s(data['dispatch_info']).trim();

  /// Кто выдал ПЛ (текст).
  String get dispatcher => _s(data['dispatcher']).trim();
  String get numberTN => _s(data['numberTN']).trim();
  num? get tonn => data['tonn'] == null ? null : num.tryParse('${data['tonn']}');
  DateTime? get loadingTime => parseTime(data['loading_time']);
  DateTime? get unloadingTime => parseTime(data['unloading_time']);
  num? get fuel => data['fuel_consumption'] == null ? null : num.tryParse('${data['fuel_consumption']}');
  String get comment => _s(data['comment']).trim();
  int? get loadingPointId => _id(data['loading_point']);
  int? get unloadingPointId => _id(data['unloading_point']);
  int? get cargoId => _id(data['gruz']);
  int? get organizationId => _id(data['organization']);
  int? get customerId => _id(data['customer']);
  int? get seasonId => _id(data['season']);
  num? get distance => data['distance'] == null ? null : num.tryParse('${data['distance']}');
  DateTime? get updatedAt => parseTime(data['updated_at']);
}

/// Маршрут — то, что в старой программе переключалось кнопкой (Прогноз-Серебро, НГОК-Нежданка, Якутск):
/// откуда, куда, что везём, для кого, приставка номера ПЛ и ТТН. Хранится на этом ПК.
class RoutePreset {
  RoutePreset({
    required this.key,
    required this.name,
    this.prefix = '',
    this.ttnPrefix = '',
    this.marsh = '',
    this.organizationId,
    this.customerId,
    this.loadingPointId,
    this.unloadingPointId,
    this.cargoId,
    this.seasonId,
    this.distance = '',
    this.validityDays = 10,
    this.color = 0,
  });

  final String key;
  String name;

  /// Приставка номера ПЛ: «ПТ-Р-» → ПТ-Р-125. Составляется сама из букв пунктов и груза
  /// (AppController.applyRouteCode); вручную — только если пункты или груз не выбраны.
  String prefix;

  /// Приставка номера ТТН: «Т_» → Т_09/25_1234 (если в номер не вписан «/»).
  String ttnPrefix;

  /// Маршрут в реестре («ПТ-Р») — код из букв пунктов и груза, как его составляет сайт.
  String marsh;
  int? organizationId;
  int? customerId;
  int? loadingPointId;
  int? unloadingPointId;
  int? cargoId;

  /// Сезон. null — текущий по датам на сайте.
  int? seasonId;
  String distance;
  int validityDays;
  int color;

  /// Маршрут умеет узнавать свои ПЛ (задана приставка, пункты или маршрут в реестре).
  bool get configured =>
      prefix.isNotEmpty || (loadingPointId != null && unloadingPointId != null) || marsh.trim().isNotEmpty;

  /// ПЛ этого маршрута (для номера, отчёта и фильтра реестра).
  bool matches(RegistryEntry e) {
    if (prefix.isNotEmpty) {
      return e.numberPL.toLowerCase().startsWith(prefix.toLowerCase()) &&
          int.tryParse(e.numberPL.substring(prefix.length).trim()) != null;
    }
    if (loadingPointId != null && unloadingPointId != null) {
      return e.loadingPointId == loadingPointId && e.unloadingPointId == unloadingPointId;
    }
    if (marsh.trim().isNotEmpty) return e.marsh.trim().toLowerCase() == marsh.trim().toLowerCase();
    return false;
  }

  Map<String, dynamic> toJson() => {
        'key': key,
        'name': name,
        'prefix': prefix,
        'ttn_prefix': ttnPrefix,
        'marsh': marsh,
        'organization': organizationId,
        'customer': customerId,
        'loading_point': loadingPointId,
        'unloading_point': unloadingPointId,
        'gruz': cargoId,
        'season': seasonId,
        'distance': distance,
        'validity_days': validityDays,
        'color': color,
      };

  factory RoutePreset.fromJson(Map<String, dynamic> j) => RoutePreset(
        key: _s(j['key']),
        name: _s(j['name']),
        prefix: _s(j['prefix']),
        ttnPrefix: _s(j['ttn_prefix']),
        marsh: _s(j['marsh']),
        organizationId: _id(j['organization']),
        customerId: _id(j['customer']),
        loadingPointId: _id(j['loading_point']),
        unloadingPointId: _id(j['unloading_point']),
        cargoId: _id(j['gruz']),
        seasonId: _id(j['season']),
        distance: _s(j['distance']),
        validityDays: _id(j['validity_days']) ?? 10,
        color: _id(j['color']) ?? 0,
      );

  RoutePreset copy() => RoutePreset.fromJson(toJson());
}

/// Первая заглавная буква названия — как на сайте (Registry._get_first_char).
String firstCapital(String s) => RegExp(r'[A-ZА-Я]').firstMatch(s)?.group(0) ?? '';

/// Код маршрута как на сайте (Registry._generate_marsh): буква погрузки, буква разгрузки, «-», буква груза.
/// Буквы — поле «Буква» в справочниках сайта, без неё — первая заглавная буква названия.
/// Погрузка «П», разгрузка «Т», груз «Р» → «ПТ-Р». Пусто, если не выбран пункт или груз.
String routeCodeOf(Ref? loading, Ref? unloading, Ref? cargo) {
  String letter(Ref? r) => r == null ? '' : (r.shortName.isNotEmpty ? r.shortName : firstCapital(r.name));
  final lp = letter(loading), up = letter(unloading), g = letter(cargo);
  return lp.isEmpty || up.isEmpty || g.isEmpty ? '' : '$lp$up-$g';
}

/// Следующий номер ПЛ маршрута: наибольший номер с этой приставкой + 1 (как maxTop + 1 в старой программе).
int nextPlNumber(Iterable<String> numbers, String prefix) {
  var max = 0;
  final p = prefix.toLowerCase();
  for (final n in numbers) {
    final s = n.trim();
    if (!s.toLowerCase().startsWith(p)) continue;
    final v = int.tryParse(s.substring(prefix.length).trim());
    if (v != null && v > max) max = v;
  }
  return max + 1;
}

/// Строка истории отправки — так же её пишет сайт (api.views.RegistryViewSet.send_to_city):
/// «13.12.2026 14:05 Отправлен в город (Софронов В.Д.): пачка 5».
String sendToCityLine(DateTime at, {String dispatcher = '', String comment = '', bool cancel = false}) {
  String two(int v) => v.toString().padLeft(2, '0');
  final who = dispatcher.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).join(' ');
  final text = comment.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).join(' ');
  return '${two(at.day)}.${two(at.month)}.${at.year} ${two(at.hour)}:${two(at.minute)} '
      '${cancel ? 'Отправка в город отменена' : 'Отправлен в город'}'
      '${who.isEmpty ? '' : ' ($who)'}${text.isEmpty ? '' : ': $text'}';
}

/// Номер ТТН как в старой программе: «1234» → «Т_09/25_1234» (месяц и год погрузки).
/// Если в номере уже есть «/», он записывается как набран.
String formatTtn(String input, String prefix, DateTime? loadingDate) {
  final s = input.trim();
  if (s.isEmpty || s.contains('/')) return s;
  return '${ttnStart(prefix, loadingDate)}$s';
}

/// Начало номера ТТН маршрута до числа: «Т_09/25_» (подсказка в поле ТТН при приёме).
String ttnStart(String prefix, DateTime? loadingDate) {
  final d = loadingDate ?? DateTime.now();
  final mm = d.month.toString().padLeft(2, '0');
  final yy = (d.year % 100).toString().padLeft(2, '0');
  return '$prefix$mm/${yy}_';
}
