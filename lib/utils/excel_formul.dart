import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:excel/excel.dart';

/// Excel dışa aktarmalarında TOPLAM hücrelerini gerçek formül (`=SUM(...)`) olarak yazar.
///
/// Neden ayrı sınıf: `excel` paketi formül hücresini `<f>…</f><v></v>` (BOŞ değerle) yazar.
/// Masaüstü Excel açılışta hesaplar ama telefon görüntüleyicileri (WhatsApp önizleme, hafif
/// dosya okuyucular) boş hücre gösterir. Bu yüzden her formülün hesaplanmış değeri de bilinir,
/// kaydedilen dosyaya `<v>` olarak gömülür ve açılışta yeniden hesaplama (`fullCalcOnLoad`) açılır:
/// hem önizleme dolu görünür, hem kullanıcı rakamı değiştirince toplam kendiliğinden güncellenir.
///
/// Kullanım: `yaz` ile formülleri yaz → `excel.save()` baytlarını `tamamla`'dan geçir.
class ExcelFormul {
  /// Sayfa adı → hücre adı ('B5') → hesaplanmış değer.
  final Map<String, Map<String, double>> _degerler = {};

  /// Sütun + satır (0 tabanlı) → 'B5'. Harf hesabı pakete bırakılır (702. sütundan sonra çökmesin).
  static String hucre(int sutun, int satir) =>
      CellIndex.indexByColumnRow(columnIndex: sutun, rowIndex: satir).cellId;

  /// Aynı sütunda [ilkSatir]..[sonSatir] (0 tabanlı, dahil) → 'B2:B9'.
  static String aralik(int sutun, int ilkSatir, int sonSatir) =>
      '${hucre(sutun, ilkSatir)}:${hucre(sutun, sonSatir)}';

  /// Aynı satırda [ilkSutun]..[sonSutun] (0 tabanlı, dahil) → 'B2:BK2'.
  static String satirAraligi(int satir, int ilkSutun, int sonSutun) =>
      '${hucre(ilkSutun, satir)}:${hucre(sonSutun, satir)}';

  /// Bir sütundaki satır aralıklarının toplamı: `SUM(B2:B4,B7:B9)`.
  /// Aralıklar ([ilk], [son]) 0 tabanlı ve dahildir; ara toplam satırlarını dışarıda bırakmak içindir.
  static String toplaFormulu(int sutun, List<(int, int)> satirAraliklari) =>
      'SUM(${satirAraliklari.map((a) => aralik(sutun, a.$1, a.$2)).join(',')})';

  /// [sheet]'in ([sutun], [satir]) hücresine `=[formul]` yazar; [deger] önizleme için gömülecek sonuçtur.
  void yaz(Sheet sheet, int sutun, int satir, String formul, double deger,
      [CellStyle? stil]) {
    final h = sheet
        .cell(CellIndex.indexByColumnRow(columnIndex: sutun, rowIndex: satir));
    h.value = FormulaCellValue(formul);
    if (stil != null) h.cellStyle = stil;
    _degerler.putIfAbsent(sheet.sheetName, () => {})[hucre(sutun, satir)] =
        deger;
  }

  bool get bos => _degerler.isEmpty;

  /// `excel.save()` baytlarına formül sonuçlarını gömer ve açılışta yeniden hesaplamayı açar.
  /// Formül yoksa baytlar aynen döner.
  List<int> tamamla(List<int> bayt) {
    if (bos) return bayt;
    final arsiv = ZipDecoder().decodeBytes(bayt);
    final sayfaDosyalari = _sayfaDosyalari(arsiv);
    final yeni = Archive();
    for (final f in arsiv.files) {
      if (!f.isFile) continue;
      var icerik = f.content as List<int>;
      if (f.name == 'xl/workbook.xml') {
        icerik = utf8.encode(_hesapla(utf8.decode(icerik)));
      } else {
        final sayfa =
            sayfaDosyalari.entries.where((e) => e.value == f.name).firstOrNull;
        final degerler = sayfa == null ? null : _degerler[sayfa.key];
        if (degerler != null) {
          icerik = utf8.encode(_degerleriGom(utf8.decode(icerik), degerler));
        }
      }
      yeni.addFile(ArchiveFile(f.name, icerik.length, icerik));
    }
    return ZipEncoder().encode(yeni) ?? bayt;
  }

  /// workbook.xml + ilişki dosyasından: sayfa adı → 'xl/worksheets/sheetN.xml'.
  static Map<String, String> _sayfaDosyalari(Archive arsiv) {
    String oku(String ad) {
      final f = arsiv.findFile(ad);
      return f == null ? '' : utf8.decode(f.content as List<int>);
    }

    final hedefler = <String, String>{}; // rId → Target
    for (final m in RegExp(r'<Relationship\b[^>]*>')
        .allMatches(oku('xl/_rels/workbook.xml.rels'))) {
      final etiket = m.group(0)!;
      final id = _oznitelik(etiket, 'Id');
      final hedef = _oznitelik(etiket, 'Target');
      if (id != null && hedef != null) hedefler[id] = hedef;
    }
    final sonuc = <String, String>{};
    for (final m
        in RegExp(r'<sheet\b[^>]*>').allMatches(oku('xl/workbook.xml'))) {
      final etiket = m.group(0)!;
      final ad = _oznitelik(etiket, 'name');
      final rid = _oznitelik(etiket, 'r:id');
      final hedef = rid == null ? null : hedefler[rid];
      if (ad == null || hedef == null) continue;
      sonuc[_xmlCoz(ad)] =
          hedef.startsWith('/') ? hedef.substring(1) : 'xl/$hedef';
    }
    return sonuc;
  }

  static String? _oznitelik(String etiket, String ad) =>
      RegExp('(?:^|\\s)${RegExp.escape(ad)}="([^"]*)"')
          .firstMatch(etiket)
          ?.group(1);

  static String _xmlCoz(String s) => s
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');

  /// `<c r="B5" …><f>…</f><v></v></c>` → boş `<v>` yerine hesaplanmış değer.
  static String _degerleriGom(String xml, Map<String, double> degerler) {
    return xml.replaceAllMapped(
        RegExp(
            r'<c\b([^>]*)>(<f>.*?</f>)<v\s*/>|<c\b([^>]*)>(<f>.*?</f>)<v></v>',
            dotAll: true), (m) {
      final oznitelikler = m.group(1) ?? m.group(3) ?? '';
      final formul = m.group(2) ?? m.group(4) ?? '';
      final r = _oznitelik(oznitelikler, 'r');
      final d = r == null ? null : degerler[r];
      if (d == null) return m.group(0)!;
      return '<c$oznitelikler>$formul<v>${_sayi(d)}</v>';
    });
  }

  static String _sayi(double d) {
    final s = d.toString();
    return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
  }

  /// workbook.xml'e `<calcPr fullCalcOnLoad="1"/>` ekler (varsa günceller).
  static String _hesapla(String xml) {
    if (xml.contains('fullCalcOnLoad')) return xml;
    if (RegExp(r'<calcPr\b').hasMatch(xml)) {
      return xml.replaceFirstMapped(
          RegExp(r'<calcPr\b'), (_) => '<calcPr fullCalcOnLoad="1"');
    }
    return xml.replaceFirst(
        '</workbook>', '<calcPr fullCalcOnLoad="1"/></workbook>');
  }
}
