// Silinen süt kaydı HİÇBİR dışa aktarmada çıkmamalı (kullanıcı şikâyeti 2026-12-02:
// "cariden süt kaydı sildim, dışarı vermede o silinen de çıkıyor").
// Kök neden bulunamadı (silme gerçek DELETE, tüm yollar canlı veri okuyor); bu test davranışı kilitler:
// ekle → sil → hem repository sorguları hem Excel dosyası silinen günü içermez.
import 'dart:io';

import 'package:excel/excel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sutyem_pro/data/repositories/sut_repository.dart';
import 'package:sutyem_pro/models/cari_model.dart';
import 'package:sutyem_pro/utils/excel_export.dart';

import '../helpers/test_db.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late Database db;

  setUpAll(() async {
    await initializeDateFormatting('tr_TR');
    tmp = await Directory.systemTemp.createTemp('silinen_sut');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => tmp.path);
    db = await testVeritabaniAc();
  });
  tearDownAll(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  test('silinen süt günü repository sorgularında ve Excel raporunda YOK; silinmeyen gün duruyor', () async {
    final cariId = await cariEkle(db, ad: 'Test', soyad: 'Claude');
    final repo = SutRepository(db);
    await repo.gunlukKaydet(cariId: cariId, tarih: '2026-12-01', sabah: 10, aksam: 5);
    await repo.gunlukKaydet(cariId: cariId, tarih: '2026-12-02', sabah: 12.5, aksam: 10.25);

    final silinecek = (await repo.getGunluk(cariId, '2026-12-02'))!;
    expect(await repo.delete(silinecek.id!), 1);

    // Cari detay ve Cariler listesi Excel'inin okuduğu iki sorgu.
    final cariyeGore = await repo.getByCari(cariId, '2026-12-01', '2026-12-02');
    final aralik = await repo.getAllInRange('2026-12-01', '2026-12-02');
    for (final liste in [cariyeGore, aralik]) {
      expect(liste.map((s) => s.tarih.substring(0, 10)), ['2026-12-01'], reason: 'silinen 2 Aralık gelmemeli');
    }

    final f = await ExcelExport.exportSutRaporu(
      cariler: [Cari(id: cariId, ad: 'Test', soyad: 'Claude')],
      sutler: aralik,
      startDate: DateTime(2026, 12, 1),
      endDate: DateTime(2026, 12, 2),
      raporAdi: 'silinen_sut',
    );
    final x = Excel.decodeBytes(f.readAsBytesSync());
    final s = x.tables['Süt Raporu']!;
    double sayi(String id) {
      final v = s.cell(CellIndex.indexByString(id)).value;
      return v is DoubleCellValue ? v.value : (v is IntCellValue ? v.value.toDouble() : -1);
    }

    // Sütunlar: A isim, B-C 1 Aralık S/A, D-E 2 Aralık S/A.
    expect([sayi('B2'), sayi('C2')], [10.0, 5.0]);
    expect([sayi('D2'), sayi('E2')], [0.0, 0.0], reason: 'silinen günün sabah/akşam hücreleri 0 olmalı');
  });
}
