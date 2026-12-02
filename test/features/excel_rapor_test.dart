// Excel dışa aktarmaları: dosya gerçekten üretilir, `excel` paketiyle geri
// okunur ve rakamlar kontrol edilir (2026-11-05 Excel taraması).
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:excel/excel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:sutyem_pro/features/cari_hesap/providers/cari_hesap_providers.dart';
import 'package:sutyem_pro/features/donem/donem_servisi.dart';
import 'package:sutyem_pro/models/cari_model.dart';
import 'package:sutyem_pro/models/sut_model.dart';
import 'package:sutyem_pro/models/urun_model.dart';
import 'package:sutyem_pro/models/yem_model.dart';
import 'package:sutyem_pro/utils/excel_export.dart';

Excel _oku(File f) => Excel.decodeBytes(f.readAsBytesSync());

Object? _deger(CellValue? v) => switch (v) {
      null => null,
      DoubleCellValue d => d.value,
      IntCellValue i => i.value.toDouble(),
      _ => v.toString(),
    };

/// Formül hücrelerini (SUM(...) + 'Sayfa'!B5 başvurusu) sayfadaki değerlerden HESAPLAR.
/// Böylece "toplam formülü doğru aralığı topluyor mu" gerçekten sınanır; eskiden sayı olan
/// toplam hücrelerinin beklenen değerleri DEĞİŞMEDİ.
class _Hesap {
  _Hesap(this.x);
  final Excel x;

  double hucre(String sayfa, String id, Set<String> yol) {
    final anahtar = '$sayfa!$id';
    expect(yol.contains(anahtar), isFalse,
        reason: 'döngüsel başvuru: $anahtar');
    final v = x.tables[sayfa]!.cell(CellIndex.indexByString(id)).value;
    return switch (v) {
      FormulaCellValue f => formul(sayfa, f.formula, {...yol, anahtar}),
      DoubleCellValue d => d.value,
      IntCellValue i => i.value.toDouble(),
      _ => 0.0, // boş / metin hücre SUM'da yok sayılır
    };
  }

  double formul(String sayfa, String f, Set<String> yol) {
    final toplam = RegExp(r'^SUM\((.*)\)$').firstMatch(f.trim());
    if (toplam != null) {
      var t = 0.0;
      for (final arg in toplam.group(1)!.split(',')) {
        t += aralik(sayfa, arg.trim(), yol);
      }
      // Excel 15 hane duyarlılıkla gösterir/karşılaştırır: 0,1+0,2 → 0,3 (kayan nokta artığı yok).
      return double.parse(t.toStringAsFixed(9));
    }
    return aralik(sayfa, f.trim(), yol);
  }

  /// 'B2:B9' | 'B2' | "'Süt Raporu'!B2"
  double aralik(String varsayilanSayfa, String arg, Set<String> yol) {
    final m = RegExp(r"^(?:'([^']+)'!)?([A-Z]+\d+)(?::([A-Z]+\d+))?$")
        .firstMatch(arg);
    expect(m, isNotNull, reason: 'desteklenmeyen formül parçası: $arg');
    final sayfa = m!.group(1) ?? varsayilanSayfa;
    final bas = CellIndex.indexByString(m.group(2)!);
    final bit = CellIndex.indexByString(m.group(3) ?? m.group(2)!);
    var t = 0.0;
    for (var r = bas.rowIndex; r <= bit.rowIndex; r++) {
      for (var c = bas.columnIndex; c <= bit.columnIndex; c++) {
        t += hucre(
            sayfa,
            CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r).cellId,
            yol);
      }
    }
    return t;
  }
}

List<List<Object?>> _satirlar(Excel x, String sayfa) {
  final h = _Hesap(x);
  final tablo = x.tables[sayfa]!;
  return [
    for (var r = 0; r < tablo.maxRows; r++)
      [
        for (var c = 0; c < tablo.maxColumns; c++)
          switch (tablo
              .cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r))
              .value) {
            FormulaCellValue f => h.formul(sayfa, f.formula, {
                '$sayfa!${CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r).cellId}'
              }),
            final v => _deger(v),
          },
      ],
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;

  setUpAll(() async {
    await initializeDateFormatting('tr_TR');
    tmp = await Directory.systemTemp.createTemp('excel_rapor');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => tmp.path);
  });
  tearDownAll(() => tmp.delete(recursive: true));

  final ali = Cari(id: 1, ad: 'ALİ', soyad: 'VELİ');
  final cetin = Cari(id: 3, ad: 'ÇETİN', soyad: 'KAYA');
  final zeki = Cari(id: 4, ad: 'ZEKİ', soyad: 'ÖZ');

  group('Süt raporu', () {
    test(
        'TOPLAM hücreleri gerçek formül: cari toplamı satır SUM, GENEL sütun SUM, 2. sayfa 1. sayfaya bağlı',
        () async {
      final f = await ExcelExport.exportSutRaporu(
        cariler: [ali, cetin],
        sutler: [
          Sut(cariId: 1, tarih: '2026-11-01', sabah: 10, aksam: 5),
          Sut(cariId: 3, tarih: '2026-11-02', sabah: 7, aksam: 3),
        ],
        startDate: DateTime(2026, 11, 1),
        endDate: DateTime(2026, 11, 2),
        raporAdi: 'formul_yapisi',
      );
      final x = _oku(f);
      String? formul(String sayfa, String id) {
        final v = x.tables[sayfa]!.cell(CellIndex.indexByString(id)).value;
        return v is FormulaCellValue ? v.formula : null;
      }

      // Sütunlar: A isim, B-C 1 Kasım S/A, D-E 2 Kasım S/A, F TOPLAM. Satır 2-3 cariler, 4 GENEL.
      expect(formul('Süt Raporu', 'F2'), 'SUM(B2:E2)');
      expect(formul('Süt Raporu', 'F3'), 'SUM(B3:E3)');
      expect(formul('Süt Raporu', 'B4'), 'SUM(B2:B3)');
      expect(formul('Süt Raporu', 'E4'), 'SUM(E2:E3)');
      expect(formul('Süt Raporu', 'F4'), 'SUM(F2:F3)');
      expect(formul('Süt Toplamları', 'B4'), "'Süt Raporu'!F2");
      expect(formul('Süt Toplamları', 'B5'), "'Süt Raporu'!F3");
      expect(formul('Süt Toplamları', 'B6'), 'SUM(B4:B5)');
      final t = _satirlar(x, 'Süt Toplamları');
      expect(t.last, ['GENEL TOPLAM', 25.0]);
    });

    test(
        'formül hücresinde hesaplanmış değer DOSYADA gömülü (telefon önizlemesi boş göstermez) + açılışta yeniden hesaplama',
        () async {
      final f = await ExcelExport.exportSutRaporu(
        cariler: [ali],
        sutler: [
          Sut(cariId: 1, tarih: '2026-11-01', sabah: 12.5, aksam: 10.25)
        ],
        startDate: DateTime(2026, 11, 1),
        endDate: DateTime(2026, 11, 1),
        raporAdi: 'gomulu_deger',
      );
      final arsiv = ZipDecoder().decodeBytes(f.readAsBytesSync());
      final xmller = [
        for (final dosya in arsiv.files)
          if (dosya.name.startsWith('xl/worksheets/'))
            String.fromCharCodes(dosya.content as List<int>),
      ];
      final hepsi = xmller.join();
      expect(hepsi, contains('<f>SUM(B2:C2)</f><v>22.75</v>'));
      expect(hepsi, isNot(contains('<v></v>')),
          reason: 'boş değerli formül kalmamalı');
      final calisma = String.fromCharCodes(
          arsiv.findFile('xl/workbook.xml')!.content as List<int>);
      expect(calisma, contains('fullCalcOnLoad="1"'));
      // Paket geri okuyabiliyor (dosya bozulmadı) ve sayfalar yerinde.
      expect(
          _oku(f).tables.keys, containsAll(['Süt Raporu', 'Süt Toplamları']));
    });

    test('3 haneli süt (12,345 kg) Excel\'de 2 haneye yuvarlanmaz; günlük hücreler toplamla tutar', () async {
      final f = await ExcelExport.exportSutRaporu(
        cariler: [ali],
        sutler: [
          Sut(cariId: 1, tarih: '2026-11-01', sabah: 12.345, aksam: 8.5),
          Sut(cariId: 1, tarih: '2026-11-02', sabah: 0.005, aksam: 0),
        ],
        startDate: DateTime(2026, 11, 1),
        endDate: DateTime(2026, 11, 2),
        raporAdi: 'uc_hane',
      );
      final x = _oku(f);
      final r = _satirlar(x, 'Süt Raporu');
      expect(r[1].sublist(0, 6), ['ALİ VELİ', 12.345, 8.5, 0.005, 0.0, closeTo(20.85, 1e-9)]);
      final t = _satirlar(x, 'Süt Toplamları');
      expect(t.sublist(3).first, ['ALİ VELİ', closeTo(20.85, 1e-9)]);
    });

    test('boş Sheet1 yok, kuruş yuvarlama, Türkçe sıra, pasif carinin sütü dahil', () async {
      final sutler = [
        Sut(cariId: 1, tarih: '2026-11-01', sabah: 0.1, aksam: 0.2),
        Sut(cariId: 4, tarih: '2026-11-02', sabah: 10, aksam: 5),
        Sut(cariId: 2, tarih: '2026-11-01', sabah: 7), // listede yok (pasif/silinmiş)
        Sut(cariId: 1, tarih: '2026-10-31', sabah: 99), // aralık dışı
      ];
      final f = await ExcelExport.exportSutRaporu(
          cariler: [zeki, cetin, ali],
          sutler: sutler,
          startDate: DateTime(2026, 11, 1),
          endDate: DateTime(2026, 11, 2),
          raporAdi: 'sut');
      final x = _oku(f);
      expect(x.tables.keys.toList(), ['Süt Raporu', 'Süt Toplamları']);
      final r = _satirlar(x, 'Süt Raporu');
      expect(r[0].length, 1 + 2 * 2 + 1);
      expect(r.map((s) => s.first).toList(), [
        'İsim Soyisim / Günler', 'ALİ VELİ', 'ÇETİN KAYA', 'Silinmiş/pasif cari #2', 'ZEKİ ÖZ', 'GENEL TOPLAM',
      ]);
      expect(r[1], ['ALİ VELİ', 0.1, 0.2, 0.0, 0.0, 0.3]);
      expect(r[3].last, 7.0);
      // GENEL TOPLAM = aralıktaki TÜM kayıtlar (0.3 + 15 + 7)
      expect(r[5], ['GENEL TOPLAM', 7.1, 0.2, 10.0, 5.0, 22.3]);

      // 2. sayfa: her cari tek satır, yalnız toplam — 1. sayfayla aynı sıra ve rakam.
      final t = _satirlar(x, 'Süt Toplamları');
      expect(t[0].first, 'Süt Toplamları — 01.11.2026 - 02.11.2026');
      expect(t[2], ['İsim Soyisim', 'Toplam (kg)']);
      expect(t.sublist(3), [
        ['ALİ VELİ', 0.3],
        ['ÇETİN KAYA', 0.0],
        ['Silinmiş/pasif cari #2', 7.0],
        ['ZEKİ ÖZ', 15.0],
        ['GENEL TOPLAM', 22.3],
      ]);
    });

    test('bir yıllık aralık çökmez (702. sütun) ve hızlıdır', () async {
      final cariler = [for (var i = 1; i <= 40; i++) Cari(id: i, ad: 'CARİ$i', soyad: 'X')];
      final sutler = <Sut>[];
      for (var g = DateTime(2026, 1, 1); g.year == 2026; g = DateTime(g.year, g.month, g.day + 1)) {
        final t = '${g.year}-${g.month.toString().padLeft(2, '0')}-${g.day.toString().padLeft(2, '0')}';
        for (final c in cariler) {
          sutler.add(Sut(cariId: c.id!, tarih: t, sabah: 1.5, aksam: 2.25));
        }
      }
      final sw = Stopwatch()..start();
      final f = await ExcelExport.exportSutRaporu(
          cariler: cariler,
          sutler: sutler,
          startDate: DateTime(2026, 1, 1),
          endDate: DateTime(2026, 12, 31),
          raporAdi: 'yillik');
      sw.stop();
      // ignore: avoid_print
      print('Yıllık süt raporu (40 cari × 365 gün): ${sw.elapsedMilliseconds} ms');
      final r = _satirlar(_oku(f), 'Süt Raporu');
      expect(r[0].length, 1 + 365 * 2 + 1);
      expect(r.last.first, 'GENEL TOPLAM');
      expect(r.last.last, 40 * 365 * 3.75);
      expect(sw.elapsed, lessThan(const Duration(seconds: 20)));
    });
  });

  // v16: sütunlar = aralıkta kaydı olan ürünler (ürün sırasıyla, "Ad (birim)");
  // aynı cari + aynı günün ürünleri tek satır; TOPLAM (kg) yalnız kg ürünleri.
  const urunler = [
    Urun(id: 1, ad: 'Süt Yemi', sira: 1),
    Urun(id: 2, ad: 'Besi Yemi', sira: 2),
    Urun(id: 3, ad: 'B. Başlangıç', sira: 3),
    Urun(id: 6, ad: 'Tavuk Yemi', sira: 6),
    Urun(id: 7, ad: 'Gübre', birim: 'çuval', sira: 7),
  ];

  group('Yem raporu', () {
    test('cariye göre gruplu, ürün sütunları, aynı gün tek satır, çağıranın listesi değişmez', () async {
      final yemler = [
        Yem(cariId: 4, tarih: '2026-11-03', urunId: 1, miktar: 50),
        Yem(cariId: 1, tarih: '2026-11-02', urunId: 2, miktar: 25.5),
        Yem(cariId: 1, tarih: '2026-11-01', urunId: 1, miktar: 0.1),
        Yem(cariId: 1, tarih: '2026-11-01', urunId: 3, miktar: 0.2),
        Yem(cariId: 2, tarih: '2026-11-01', urunId: 6, miktar: 10),
        Yem(cariId: 2, tarih: '2026-11-01', urunId: 7, miktar: 2),
      ];
      final onceki = yemler.map((y) => y.tarih).toList();
      final f = await ExcelExport.exportYemRaporu(
          cariler: [zeki, ali],
          yemler: yemler,
          urunler: urunler,
          startDate: DateTime(2026, 11, 1),
          endDate: DateTime(2026, 11, 30),
          raporAdi: 'yem');
      expect(yemler.map((y) => y.tarih).toList(), onceki, reason: 'ekrandaki liste sıralanmamalı');
      final x = _oku(f);
      expect(x.tables.keys.toList(), ['Yem Raporu']);
      final r = _satirlar(x, 'Yem Raporu');
      expect(r.first, [
        'İsim Soyisim', 'Tarih', 'Süt Yemi (kg)', 'Besi Yemi (kg)', 'B. Başlangıç (kg)', 'Tavuk Yemi (kg)', 'Gübre (çuval)',
        'TOPLAM (kg)',
      ]);
      expect(r.map((s) => s.first).toList(), [
        'İsim Soyisim', 'ALİ VELİ', 'ALİ VELİ', 'ALİ VELİ — toplam',
        'Silinmiş/pasif cari #2', 'ZEKİ ÖZ', 'GENEL TOPLAM',
      ]);
      expect(r[1], ['ALİ VELİ', '01.11.2026', 0.1, 0.0, 0.2, 0.0, 0.0, closeTo(0.3, 1e-9)]);
      expect(r[3], ['ALİ VELİ — toplam', null, 0.1, 25.5, 0.2, 0.0, 0.0, closeTo(25.8, 1e-9)]);
      expect(r[4], ['Silinmiş/pasif cari #2', '01.11.2026', 0.0, 0.0, 0.0, 10.0, 2.0, 10.0],
          reason: 'çuval TOPLAM (kg)\'a girmez');
      expect(r.last, ['GENEL TOPLAM', null, 50.1, 25.5, 0.2, 10.0, 2.0, closeTo(85.8, 1e-9)]);
    });
  });

  test('Süt ve yem (Excel yedeği): süt, süt toplamları, yem sayfaları', () async {
    final f = await ExcelExport.exportSutVeYemRaporu(
        cariler: [ali],
        sutler: [Sut(cariId: 1, tarih: '2026-11-01', sabah: 3)],
        yemler: [Yem(cariId: 1, tarih: '2026-11-01', urunId: 1, miktar: 2)],
        urunler: urunler,
        startDate: DateTime(2026, 11, 1),
        endDate: DateTime(2026, 11, 30),
        raporAdi: 'ikisi');
    final x = _oku(f);
    expect(x.tables.keys.toSet(), {'Süt Raporu', 'Süt Toplamları', 'Yem Raporu'});
    expect(_satirlar(x, 'Süt Raporu').last.last, 3.0);
    expect(_satirlar(x, 'Yem Raporu').last.last, 2.0);
  });

  group('Hesap ekstresi', () {
    // Ekrandaki sıra: yeni → eski; aynı gün süt, yem, ödeme.
    final hareketler = <Map<String, dynamic>>[
      {'tarih': '2026-11-03', 'islemAdi': 'Ödeme', 'kredi': false, 'tutar': 100.0, 'aciklama': ''},
      {'tarih': '2026-11-02', 'islemAdi': 'Süt Alımı', 'kredi': true, 'tutar': 250.10, 'aciklama': '10 kg'},
      {'tarih': '2026-11-02', 'islemAdi': 'Yem Verişi', 'kredi': false, 'tutar': 50.2, 'aciklama': ''},
    ];

    test('eskiden yeniye, yürüyen bakiye, adında "/" olan cari', () async {
      final f = await ExcelExport.exportCariHesapEkstresi(
          cariAdi: 'AHMET / MEHMET',
          hareketler: hareketler,
          toplamSut: 250.1,
          toplamYem: 50.2,
          toplamOdeme: 100,
          toplamTahsilat: 0,
          kalanBakiye: 99.9);
      final x = _oku(f);
      expect(x.tables.keys.toList(), ['Hesap Ekstresi']);
      final r = _satirlar(x, 'Hesap Ekstresi');
      expect(r[1].first, 'Tüm zamanlar');
      expect(r[4], ['02.11.2026', 'Süt Alımı', '10 kg', 250.1, null, 250.1]);
      expect(r[5], ['02.11.2026', 'Yem Verişi', '', null, 50.2, 199.9]);
      expect(r[6], ['03.11.2026', 'Ödeme', '', null, 100.0, 99.9]);
      final son = r.lastWhere((s) => s.isNotEmpty && s.first != null);
      expect(son.first, startsWith('NET BAKİYE (cari ALACAKLI'));
      expect(son.last, 99.9);
    });

    test('tarih filtresi → "DÖNEM NETİ", tüm zamanların bakiyesi gibi görünmez', () async {
      final f = await ExcelExport.exportCariHesapEkstresi(
          cariAdi: 'ALİ VELİ',
          hareketler: hareketler,
          toplamSut: 250.1,
          toplamYem: 50.2,
          toplamOdeme: 100,
          toplamTahsilat: 0,
          kalanBakiye: 99.9,
          baslangic: DateTime(2026, 11, 1),
          bitis: DateTime(2026, 11, 30));
      final r = _satirlar(_oku(f), 'Hesap Ekstresi');
      expect(r[1].first, 'Dönem: 01.11.2026 – 30.11.2026');
      final metin = r.where((s) => s.isNotEmpty).map((s) => s.first).whereType<String>().toList();
      expect(metin.any((m) => m.startsWith('DÖNEM NETİ')), isTrue);
      expect(metin.any((m) => m.startsWith('NET BAKİYE')), isFalse);
    });
  });

  test('Aylık hesaplama: Sheet1 yok, fiyat eksik notu, toplamlar yuvarlı', () async {
    final f = await ExcelExport.exportHesaplamaRaporu(satirlar: [
      (cari: ali, ozet: const AylikCariOzet(cariId: 1, sutKg: 0.1, sutFiyat: 20, sutTutar: 2, genelBakiye: 2)),
      (cari: cetin, ozet: const AylikCariOzet(cariId: 3, sutKg: 0.2, fiyatEksik: true)),
    ], ayAdi: 'Kasım_2026');
    final x = _oku(f);
    expect(x.tables.keys.toList(), ['Aylık Hesaplama']);
    final r = _satirlar(x, 'Aylık Hesaplama');
    expect(r[2].last, startsWith('FİYAT EKSİK'));
    expect(r[3][0], 'GENEL TOPLAM');
    expect(r[3][1], 0.3);
    expect(r[3][2], isNull, reason: 'fiyat toplanmaz');
  });

  test('Hakediş bordrosu: Sheet1 yok, dönem sonu toplamı', () async {
    final f = await ExcelExport.exportHakedisBordrosu(satirlar: [
      (
        cari: ali,
        satir: const HakedisSatiri(cariId: 1, devir: 10, sutKg: 100, sutFiyat: 20, sutTutar: 2000, yemTutar: 500.55)
      ),
      (cari: cetin, satir: const HakedisSatiri(cariId: 3, devir: -0.1, odeme: 0.2)),
    ], ayAdi: 'Ekim 2026', kapali: true);
    final x = _oku(f);
    expect(x.tables.keys.toList(), ['Hakediş Ekim 2026']);
    final r = _satirlar(x, 'Hakediş Ekim 2026');
    expect(r[3][9], 1509.45);
    expect(r[5][0], 'TOPLAM');
    expect(r[5][1], 9.9);
    expect(r[5][9], 1509.15);
  });

  test('dosya adı temizliği', () {
    expect(ExcelExport.dosyaAdi('Hesap_Ekstresi_A/B: "C"?'), 'Hesap_Ekstresi_A_B_C_');
    expect(ExcelExport.dosyaAdi('Hakedis_Ekim 2026'), 'Hakedis_Ekim_2026');
  });
}
