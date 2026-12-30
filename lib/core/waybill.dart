import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Данные для бланка путевого листа (шаблон shablon.xlsx из программы «Пост»).
class WaybillForm {
  WaybillForm({
    required this.numberPl,
    required this.dateFrom,
    required this.dateTo,
    this.organization = '',
    this.customer = '',
    this.loadingPlace = '',
    this.unloadingPlace = '',
    this.cargo = '',
    this.distance = '',
    this.dispatcher = '',
    this.brand = '',
    this.numberCar = '',
    this.driverName = '',
    this.driverLicense = '',
    this.snils = '',
    this.secondDriverName = '',
    this.secondDriverLicense = '',
    this.secondSnils = '',
  });

  final String numberPl;
  final String dateFrom;
  final String dateTo;
  final String organization;
  final String customer;
  final String loadingPlace;
  final String unloadingPlace;
  final String cargo;
  final String distance;
  final String dispatcher;
  final String brand;
  final String numberCar;
  final String driverName;
  final String driverLicense;
  final String snils;
  final String secondDriverName;
  final String secondDriverLicense;
  final String secondSnils;

  /// Метки шаблона → значения. На обороте метки пишутся с пробелом ({loading place}).
  Map<String, String> get placeholders => {
        'number_pl': numberPl,
        'date_from': dateFrom,
        'date_to': dateTo,
        'organization': organization,
        'customer': customer,
        'loading_place': loadingPlace,
        'loading place': loadingPlace,
        'unloading_place': unloadingPlace,
        'unloading place': unloadingPlace,
        'cargo': cargo,
        'distance': distance,
        'dispatcher': dispatcher,
        'brand': brand,
        'number_car': numberCar,
        'driver_name': driverName,
        'driver_license': driverLicense,
        'snils': snils,
        'second_driver_name': secondDriverName,
        'second_driver_license': secondDriverLicense,
        'second_snils': secondSnils,
      };
}

class WaybillError implements Exception {
  WaybillError(this.message);
  final String message;
  @override
  String toString() => message;
}

String _xml(String s) => const HtmlEscape(HtmlEscapeMode.element).convert(s).replaceAll('"', '&quot;');

/// Заполнить шаблон: метки {…} заменяются прямо в xlsx, поэтому оформление бланка, ширина колонок,
/// рамки и настройки печати остаются как в шаблоне. Excel пересчитает ссылки (=E14, =L46) при открытии.
Uint8List fillWaybill(List<int> template, WaybillForm form) => fillTemplate(template, form.placeholders);

/// Подставить значения меток в xlsx. [trim] — убрать строки листа ниже lastRow (и сократить область печати
/// с oldRow): так на обороте ПЛ спецтехники остаётся столько дней, сколько в месяце.
Uint8List fillTemplate(List<int> template, Map<String, String> placeholders,
    {({String sheet, int lastRow, int oldRow})? trim}) {
  final Archive src;
  try {
    src = ZipDecoder().decodeBytes(template);
  } catch (_) {
    throw WaybillError('Шаблон путевого листа повреждён (это не файл .xlsx).');
  }
  // Текст либо в общей таблице строк (так пишет Excel), либо прямо в ячейках листа (inlineStr).
  if (src.findFile('xl/sharedStrings.xml') == null &&
      !src.files.any((f) => f.name.startsWith('xl/worksheets/') && f.isFile && utf8.decode(f.content, allowMalformed: true).contains('inlineStr'))) {
    throw WaybillError('В шаблоне нет текстовых ячеек — проверьте файл шаблона.');
  }
  final values = {for (final e in placeholders.entries) '{${e.key}}': _xml(e.value)};
  final out = Archive();
  for (final f in src.files) {
    if (!f.isFile) continue;
    var bytes = f.content;
    final name = f.name;
    if (name == 'xl/sharedStrings.xml' || (name.startsWith('xl/worksheets/') && name.endsWith('.xml'))) {
      var text = utf8.decode(bytes);
      for (final e in values.entries) {
        text = text.replaceAll(e.key, e.value);
      }
      if (trim != null && name == trim.sheet) text = _trimRows(text, trim.lastRow);
      bytes = Uint8List.fromList(utf8.encode(text));
    } else if (name == 'xl/workbook.xml') {
      var text = utf8.decode(bytes);
      if (!text.contains('fullCalcOnLoad')) text = text.replaceFirst('<calcPr ', '<calcPr fullCalcOnLoad="1" ');
      if (trim != null) text = text.replaceAll('\$${trim.oldRow}<', '\$${trim.lastRow}<');
      bytes = Uint8List.fromList(utf8.encode(text));
    }
    out.addFile(ArchiveFile.bytes(name, bytes));
  }
  return ZipEncoder().encodeBytes(out);
}

String _trimRows(String xml, int last) {
  var text = xml.replaceAllMapped(RegExp(r'<row r="(\d+)"(?:[^>]*/>|[^>]*>.*?</row>)', dotAll: true),
      (m) => int.parse(m[1]!) > last ? '' : m[0]!);
  var merges = 0;
  text = text.replaceAllMapped(RegExp(r'<mergeCell ref="[A-Z]+\d+:[A-Z]+(\d+)"\s*/>'), (m) {
    if (int.parse(m[1]!) > last) return '';
    merges++;
    return m[0]!;
  });
  return text.replaceFirst(RegExp(r'<mergeCells count="\d+"'), '<mergeCells count="$merges"');
}

/// Метки, которые остались незаполненными в шаблоне (для проверки своего шаблона в настройках).
Set<String> templatePlaceholders(List<int> template) {
  final a = ZipDecoder().decodeBytes(template);
  final f = a.findFile('xl/sharedStrings.xml');
  if (f == null) return {};
  return {for (final m in RegExp(r'\{([a-z_ ]+)\}').allMatches(utf8.decode(f.content))) m.group(1)!};
}

/// Имя файла: «Путевой лист НГОК-125 от 09.12.2026.xlsx» (без символов, запрещённых в Windows).
String waybillFileName(String number, String date) =>
    'Путевой лист ${number.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')} от $date.xlsx';
