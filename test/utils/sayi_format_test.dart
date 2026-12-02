import 'package:flutter_test/flutter_test.dart';
import 'package:sutyem_pro/utils/sayi_format.dart';

void main() {
  group('sayiCoz', () {
    test('boş giriş 0 kabul edilir', () {
      expect(sayiCoz(''), 0);
      expect(sayiCoz('   '), 0);
    });

    test('virgül ve nokta ondalık ayırıcıdır', () {
      expect(sayiCoz('12,5'), 12.5);
      expect(sayiCoz('12.5'), 12.5);
      expect(sayiCoz(' 40 '), 40);
      expect(sayiCoz(',5'), 0.5);
      expect(sayiCoz('12.'), 12);
    });

    test('Türk usulü binlik ayırıcı', () {
      expect(sayiCoz('1.250,5'), 1250.5);
      expect(sayiCoz('12.345.678,25'), 12345678.25);
    });

    test('geçersiz girişler 0 DEĞİL null döner (sessiz veri kaybı yok)', () {
      for (final hatali in ['12,5x', 'abc', '1.2.3', '1,2,3', '-5', '1e5', '1,250.5', '--', '.']) {
        expect(sayiCoz(hatali), isNull, reason: '"$hatali" reddedilmeli');
      }
    });
  });

  group('kurusaYuvarla', () {
    test('kayan nokta artıklarını temizler', () {
      expect(kurusaYuvarla(0.1 + 0.2), 0.3);
      expect(kurusaYuvarla(12.345), 12.35);
      expect(kurusaYuvarla(-12.345), -12.35);
      expect(kurusaYuvarla(37.5 * 18.75), 703.13);
    });
  });

  group('sayiGoster', () {
    test('gereksiz sıfır göstermez', () {
      expect(sayiGoster(12), '12');
      expect(sayiGoster(12.5), '12,5');
      expect(sayiGoster(12.25), '12,25');
      expect(sayiGoster(12.340000000000001), '12,34');
      expect(sayiGoster(0), '0');
    });

    test('REGRESYON: toplam tek haneye yuvarlanmaz (47.8 + 30.54 = 78.34)', () {
      expect(sayiGoster(47.8 + 30.54), '78,34');
      expect(sayiGoster(12.0001), '12', reason: 'eskiden "12.0" çıkıyordu; kayan nokta artığı gizlenir');
      expect(sayiGoster(25.0), '25');
      expect(sayiGoster(-0.0001), '0');
      // 2026-11-13: gerçek 3 haneli kg (terazi 12,345) artık 2 haneye yuvarlanmaz.
      expect(sayiGoster(12.345), '12,345');
      expect(sayiGirdi(12.345), '12,345');
      expect(sayiCoz(sayiGirdi(12.345)), 12.345, reason: 'kutuya geri yazılan değer birebir aynı okunur');
      expect(sayiCoz(sayiGirdi(1500)), 1500);
    });
    test('Ondalık ayırıcı VİRGÜL (2026-12-02: ekranda 12.5 kg, giriş 12,5 idi)', () {
      expect(sayiGoster(9.5), '9,5');
      expect(sayiGoster(1234.5), '1234,5');
      expect(sayiGoster(355), '355');
      expect(sayiGoster(0.25), '0,25');
      expect(sayiGoster(-12.5), '-12,5');
      // Gösterilen metin kutuya yazılıp tekrar okunabilir: değer değişmez.
      for (final v in [0.0, 0.5, 9.5, 12, 12.25, 12.345, 78.34, 1500, 1234.5]) {
        expect(sayiCoz(sayiGoster(v.toDouble())), v, reason: '$v gösterilip geri okununca aynı olmalı');
      }
    });
  });

  group('fiyatGoster', () {
    test('her zaman 2 hane, virgüllü', () {
      expect(fiyatGoster(25.6), '25,60');
      expect(fiyatGoster(25), '25,00');
      expect(fiyatGoster(0), '0,00');
      expect(fiyatGoster(12.345), '12,35', reason: 'yarım kuruş yukarı (kurusaYuvarla)');
      expect(fiyatGoster(1234.5), '1234,50');
    });
  });

  group('fiyatKutusuDokunulmadi', () {
    test('REGRESYON: kutuya yazılan ön dolgu dokunulmadıysa fiyat DEĞİŞMİŞ sayılmaz', () {
      for (final v in [25.6, 18.5, 12.345, 0.01, 1234.5, 30.0]) {
        expect(fiyatKutusuDokunulmadi(fiyatGoster(v), v), isTrue, reason: '$v ön dolgusu dokunulmadı');
      }
    });
    test('nokta / sondaki sıfır aynı sayıdır; gerçekten değişen değer değişmiştir', () {
      expect(fiyatKutusuDokunulmadi('25.60', 25.6), isTrue);
      expect(fiyatKutusuDokunulmadi('25,6', 25.6), isTrue);
      expect(fiyatKutusuDokunulmadi('25,61', 25.6), isFalse);
      expect(fiyatKutusuDokunulmadi('26', 25.6), isFalse);
    });
    test('kayıtlı fiyat yoksa / metin geçersizse "dokunulmadı" denmez', () {
      expect(fiyatKutusuDokunulmadi('', 0), isFalse);
      expect(fiyatKutusuDokunulmadi('0', 0), isFalse);
      expect(fiyatKutusuDokunulmadi('abc', 25.6), isFalse);
      expect(fiyatKutusuDokunulmadi('1.500', 1500), isFalse, reason: 'belirsiz binlik → sayiCoz null');
    });
  });
}
