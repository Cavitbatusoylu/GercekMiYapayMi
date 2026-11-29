# Yapay Zekâ mı, Gerçek mi?

Görsellerin gerçek fotoğraf mı yoksa yapay zekâ ürünü mü olduğunu tahmin etmeye dayalı bir oyun. İki kullanım şekli var:

- **Bireysel test (stand):** Ziyaretçi standdaki tablette (kiosk modu) ya da QR kodu okutup kendi telefonunda görselleri tek tek tahmin eder; sonunda dedektif rozeti, ziyaretçilerle karşılaştırma, günün sıralaması ve paylaşılabilir sonuç kartı alır.
- **Sınıf yarışması:** Öğretmen tahtada oda açar, öğrenciler QR ile katılıp telefondan oy verir; puanlar, seri bonusu, "Eminim ×2" bahsi ve kürsü ekranı vardır. Telefonsuz sınıflar için "Tahtadan işaretle" modu da bulunur.

Canlı site: https://yz-mi-gercek-mi.vercel.app

## Sayfalar

| Dosya | Adres | İçerik |
|---|---|---|
| `index.html` / `stand.html` | `/`, `/stand` | Stand yönetim paneli: görsel seti, yayınlama, QR afişi, günlük istatistikler |
| `test.html` | `/test?deste=KOD` (`&kiosk=1`) | Ziyaretçinin bireysel testi; kiosk modunda açılış ekranı ve otomatik başa dönüş |
| `yarisma.html` | `/yarisma` | Sınıf yarışması (öğretmen ekranı), görsel bankası, öğretmen rehberi |
| `katil.html` | `/katil?oda=KOD` | Yarışmada öğrencinin telefon ekranı |
| `logo.svg`, `favicon.svg` | | Logo |

Hepsi bağımlılıksız, tek dosyalık HTML sayfalarıdır. `supabase-js` ve `qrcode-generator` jsDelivr üzerinden yüklenir. Build adımı yoktur; Vercel'e statik olarak yüklenir (`vercel.json` yalnızca `cleanUrls` açar).

## Arka uç (Supabase)

`supabase/migrations/` altındaki iki migration tabloları, RLS kurallarını, RPC fonksiyonlarını ve `yzg` görsel deposunu oluşturur. Tarayıcı yalnızca herkese açık (publishable) anahtarı kullanır; yazma işlemlerinin hepsi `security definer` fonksiyonlarla yapılır ve oda/deste yönetimi, oluşturan cihazda saklanan gizli anahtarla korunur.

- Görsel bankası öğretmenin/organizatörün tarayıcısında (IndexedDB) durur; yalnızca oyun başlatılırken ya da deste yayınlanırken depoya yüklenir.
- Yarışma odaları 2 gün sonra otomatik silinir; depodaki görseller silinmez.
