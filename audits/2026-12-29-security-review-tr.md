# TipBoxCoin kontratlarının güvenlik incelemesi

Sürüm 1.1 · 29 Aralık 2026

> **Bu, bağımsız bir denetim değildir.** Proje, kendi kontratlarını yapay zekâ yardımıyla inceledi. Henüz hiçbir dış firma kontrol etmedi.

## Kısaca

- Dışarıdan birinin bu kontratlardan para çekmesinin, iki kez ödeme almasının ya da eşit paydan fazlasını almasının bir yolunu bulmadık.
- Kritik ya da yüksek riskli bir şey bulmadık. 3 orta ve 6 düşük riskli bulgu var. Üçü giderildi, üçü azaltıldı, üçü açık duruyor.
- Geriye kalan en büyük risk projeye duyulan güvendir. Köprünün sahip anahtarını elinde tutan kişi, bir değişikliği duyurduktan iki gün sonra köprüdeki bütün parayı alabilir.
- Bağımsız bir firma denetleyene kadar köprüye yalnızca küçük miktarlar koy.

## Neler incelendi

| Kontrat | Görevi | Durumu |
|---|---|---|
| TipxBridge.sol | TipBoxCoin ile BNB Smart Chain arasındaki köprü | 29 Aralık 2026’dan beri çalışıyor |
| TipPools.sol | BNB Smart Chain’de USDT ile eşit bahşiş havuzları | 29 Aralık 2026’dan beri çalışıyor |
| BahsisHavuzu.sol | TIPX ile eşit bahşiş havuzları | çalışıyor |
| TipBox.sol | Doğrudan bahşiş ve hediye bağlantıları | çalışıyor |
| TokenFabrikasi.sol | Token basar ve kimin kontrat kurabileceğine karar verir | çalışıyor |
| ReserveLock.sol | 20.000.000 TIPX’i on yıl kilitli tutar | çalışıyor |

Çalışan bütün kontratların kodunu ağlardan okuduk. Kod, yayımlanan kaynakların derlenmiş hâliyle baytı baytına aynıdır.

Çalışan kontratlar değiştirilemez. TipxBridge.sol ve TipPools.sol kurulmadan önce bu inceleme üzerine düzeltildi, düzeltilmiş hâlleri yeniden incelendi.

Rapor yalnızca kontratları kapsar. Çevrelerindeki programlar, yani köprünün iki imzacısı, web sitesi ve düğüm yazılımı, bu raporun parçası değildir.

## Nasıl kontrol ettik

- **İki ayrı okuma.** Kontratların yazılmasına da yardım eden yapay zekâ, onları satır satır okudu. Ayrı çalışan ikinci bir yapay zekâ yalnızca kodu ve projenin herkese açık sözlerini gördü, kendi görüşünü oluşturdu, sonra düzeltmeleri kontrol etti. İkisi de aynı tür yapay zekâ modelidir; bu yüzden aynı şeyleri gözden kaçırmış olabilirler.
- **Rastgele saldırılar.** Programlar, kontratların kopyaları üzerinde bir milyondan fazla rastgele adım denedi: transferler, yanlış ve çalınmış imzalar, personel değişiklikleri, ödeme alamayan kişiler, zamanda atlamalar. Her adımdan sonra para, ayrı tutulan bir defterle karşılaştırıldı.
- **İspatlar.** Bir çözücü, 12 kuralı olası her miktar, zaman ve adres için denetledi; örneğin rezerv kilidinin açılış tarihlerini. Hiçbiri bozulamadı.
- **Bilerek yapılan hatalar.** İki yeni kontratın 140 hatalı sürümünü hazırladık. Testler hepsini fark etti.
- **Otomatik tarama.** Slither, son kod için 80 uyarı verdi. Her birine baktık, hiçbiri gerçek bir hata değil.
- **Derleyici ve kütüphane.** Solidity 0.8.30’un bilinen 13 hatası var. Hiçbiri bu kontratları etkilemiyor. OpenZeppelin dosyaları resmî 5.6.1 sürümüyle birebir aynı.
- **Gerçek USDT.** BNB Smart Chain’deki USDT kontratını okuduk. Gönderilen miktar eksiksiz varıyor. Kontratta kara liste, durdurma ya da kodu değiştirme yolu yok. Sahibi yeni USDT basabiliyor.

## Bulgular

| No | Risk | Bulgu | Durumu |
|---|---|---|---|
| M-1 | orta | Köprünün sahip anahtarı, iki gün sonra köprüyü tek başına yönetir | azaltıldı |
| M-2 | orta | Tek bir kişi köprünün günlük sınırını doldurabilir | azaltıldı |
| M-3 | orta | Gelecek bahşişleri kimin paylaşacağına yönetici karar verir | açık, kodla çözülemez |
| L-1 | düşük | Başlamış bir transfer takılı kalabilir | açık |
| L-2 | düşük | İmzacılar boş transferlerle sıra numaralarını tüketebilirdi | giderildi |
| L-3 | düşük | Duyurulan değişikliklerin süresi hiç dolmuyordu | giderildi |
| L-4 | düşük | Tek bir kişi, yanlışlıkla gönderilen bir tokenin paylaşılmasını engelleyebilirdi | giderildi |
| L-5 | düşük | Çalışan bir bahşiş havuzu devredilince yardımcılar ve “onaylı” işareti kalıyor | azaltıldı |
| L-6 | düşük | Çalışan bir bahşiş havuzuna gönderilen kazım ödülleri kaybolur | açık |

### M-1. Köprünün sahip anahtarı, iki gün sonra köprüyü tek başına yönetir

Köprünün sahibi, projenin bir cüzdanıdır. Sahip, duyurduktan iki gün sonra imzacıları değiştirebilir ve sınırları yükseltebilir; bu sırada köprüyü durdurabilir. Bu yüzden anahtarı çalan biri köprüdeki bütün parayı alabilir.

Ne değişti: Sahipliğin devri de artık iki gün sürer; böylece gerçek sahip, hırsızın yaptığı değişikliği geri alabilir. Bir imzacının durdurması artık yenilenmezse üç gün sonra biter; önceden, sahibin anahtarı kaybolmuşsa tek bir durdurma köprüyü sonsuza dek kilitlerdi. Köprü sayfası duyurulan her değişikliği gösterir.

Ne kaldı: Riskin kendisi. Anahtar hem hırsızda hem gerçek sahipteyse ikisi de ötekinin değişikliğini iptal edebilir ve köprü yeni bir anahtara geçirilemez. Başka hiçbir iş için kullanılmayan bir donanım cüzdanı ve köprüde küçük miktarlar öneriyoruz.

### M-2. Tek bir kişi köprünün günlük sınırını doldurabilir

Başlangıçta her yönde günde 10.000 TIPX geçebilir. Bu kadar TIPX’i olan biri onu her gün gidip geri gönderebilir, yalnızca ağ ücretlerini öder ve başkalarına yer bırakmaz. Kimse para kaybetmez.

Ne değişti: Sınır artık transferin başında da sayılır. Gün dolunca köprü, parayı daha cüzdandan çıkmadan geri çevirir. Önceden para öbür uçta günlerce bekleyebilirdi.

Ne kaldı: Böyle biri yine de bir günün sınırını doldurabilir; o zaman başkaları ertesi günü bekler. Bunu her gün yapan biri, sürdürdüğü sürece başkalarını dışarıda bırakabilir.

### M-3. Gelecek bahşişleri kimin paylaşacağına yönetici karar verir

Kontrat her bahşişi personel listesindeki kişilere eşit böler; listeyi yönetici tutar. Dürüst olmayan bir yönetici listeye kendi cüzdanlarını ekleyebilir ya da bahşiş gelmeden önce insanları listeden çıkarabilir. Bu, TIPX ve USDT havuzları için, ayrıca yöneticinin atadığı yardımcılar için de geçerlidir.

Gelmiş bahşişler güvendedir: Ne yönetici ne de proje onları alabilir ya da dağıtımı geciktirebilir.

Ne kaldı: Bir kontrat, işletmede gerçekten kimin çalıştığını bilemez. Her havuzdaki kişi sayısı herkese açıktır; ekip bunu gerçek ekiple karşılaştırabilir.

### L-1. Başlamış bir transfer takılı kalabilir

Bu, proje öbür uçtaki günlük sınırı transferin miktarının altına indirirse ya da alıcı, TIPX alamayan bir kontratsa olur. Para kaybolmaz ama onu yalnızca proje serbest bırakabilir.

Köprü sayfası, alıcı olarak bir kontratın adresini zaten kabul etmiyor. Kontrat da artık en büyük transferin kendi tarafındaki günlük sınıra sığmasını şart koşuyor. İki taraf birbirini denetleyemez; bu yüzden proje sınırları iki tarafta eşit tutmalıdır.

### L-2. İmzacılar boş transferlerle sıra numaralarını tüketebilirdi

İki imzacı birlikte 0 TIPX’lik transferleri tamamlayıp sonraki transferlerin numaralarını kapatabilirdi. Artık her transfer en az 1 TIPX olmak zorundadır ve günlük sınırdan düşer.

### L-3. Duyurulan değişikliklerin süresi hiç dolmuyordu

Bir kez duyurulan değişiklik, yıllar sonra yeni bir duyuru olmadan uygulanabilirdi. Artık yedi gün içinde uygulanması ya da yeniden duyurulması gerekir.

### L-4. Tek bir kişi, yanlışlıkla gönderilen bir tokenin paylaşılmasını engelleyebilirdi

Bir USDT havuzuna başka bir token gönderilirse ekip arasında paylaşılır. O tokeni alamayan tek bir kişi, paylaşımı herkes için durduruyordu. Kontrat artık o kişiyi atlar; onun payı bir sonraki çağrıda yeniden herkese bölünür.

### L-5. Çalışan bir bahşiş havuzu devredilince yardımcılar ve “onaylı” işareti kalıyor

Bir TIPX havuzunun yöneticisi değişince kontrat, eski yöneticinin yardımcılarını ve “onaylı” işaretini korur. Çalışan kontrat değiştirilemez.

Ne değişti: Web sitesi, devirden sonra proje yeni yöneticiyi kontrol edene kadar işareti kaldırır. Yeni yöneticiye bütün yardımcıları gösterir; yönetici onları orada çıkarabilir. USDT havuzları ikisini de kendiliğinden siler.

### L-6. Çalışan bir bahşiş havuzuna gönderilen kazım ödülleri kaybolur

Havuz yalnızca bir işlemle gelen TIPX’i bölebilir. Ağın işlemsiz yazdığı paralar, örneğin kazım ödülleri, sonsuza dek havuzun adresinde kalır. Kazım cüzdanı olarak asla bir havuzun adresini yazma.

## Daha küçük notlar

- Bir imzacı, sahip onu değiştirene kadar köprüyü tekrar tekrar durdurabilir; değiştirmek iki gün sürer. Kimsenin yenilemediği durdurma, sorun çözülmemiş olsa bile üç gün sonra biter. İki imzacıdan biri yoksa hiçbir transfer tamamlanmaz.
- Günlük sınır, UTC’ye göre takvim gününü sayar. Gece yarısı çevresinde kısa sürede iki günlük sınır geçebilir.
- Transfer başına 2.500 TIPX sınırına, transferin başladığı yerde bakılır. Kuralı çiğneyen imzacılar bir günün bütün sınırını tek seferde serbest bırakabilir.
- Bir transfer tamamlandıktan sonra TipBoxCoin ağının geçmişi değiştirilirse karşılığı olmayan tokenler kalabilir. Bu yüzden imzacılar 120 blok bekler ve daha eski blokları değiştiren bir zinciri reddeder.
- Cüzdandan doğrudan köprüye gönderilen TIPX, BNB Smart Chain’de aynı adrese gelir. Borsadan çekim için bu yanlıştır, çünkü adres borsaya aittir.
- Köprü tokenine yanlışlıkla gönderilen başka tokenler kaybolur.
- Herkes istediği adla bahşiş havuzu açabilir. Web sitesi önce onaylı havuzları gösterir.
- Bahşiş havuzları, ödemenin üstüne ayrıca ücret kesen tokenleri desteklemez. BNB Smart Chain’deki USDT bunu yapmaz.
- Yanlışlıkla gönderilen bir tokenin paylaşımı yaklaşık 300 kişiye kadar olan ekiplerde çalışır, her alışılmadık tokende çalışmaz. Normal dağıtımda böyle bir sınır yoktur.
- Yeni bir TIPX havuzunun adresi, bloğu artık değişemez olunca kesinleşir. Web sitesi yöneticiden, kare kodu bastırmadan önce 15 dakika beklemesini ister.
- Hediye bağlantısı kimin elindeyse hediyeyi o alabilir.
- Rezerv kilidinin adımları 365 gündür; bu yüzden tarihler her artık yıldan sonra bir gün kayar. Parayı alan cüzdanın anahtarı kaybolursa hâlâ kilitli olan paralar da kaybolur.

## Kim en kötü ne yapabilir

| Görev | En kötü durum |
|---|---|
| Köprünün sahibi (proje) | Köprüyü hemen durdurabilir ve duyurduktan iki gün sonra her şeyi alabilir |
| Köprünün tek bir imzacısı | Köprüyü her seferinde üç gün durdurabilir ya da imza vermeyebilir ama para taşıyamaz |
| İki imzacı birlikte | Sahip onları durdurana kadar her tarafta günde 10.000 TIPX’i, hiç başlamamış transferler için serbest bırakabilir |
| Havuz yöneticisi ya da yardımcısı | Gelecek bahşişleri kimin paylaşacağına karar verir ama gelmiş bahşişe dokunamaz, dağıtımı geciktiremez |
| İşletmeleri onaylayan (proje) | “Onaylı” işaretini verip kaldırabilir ama paraya erişemez |
| Token fabrikasının sahibi (proje) | TipBoxCoin’de kimin kontrat kurabileceğine karar verir ama başkalarının parasına erişemez |
| Rezervin alıcısı (proje) | Yılda onda bir alır, hiçbir bölümü erken açamaz |

## Neler kontrol edilmedi

- Kontratları hiçbir bağımsız firma denetlemedi.
- Köprüden şimdiye kadar yalnızca küçük bir deneme geçti, USDT havuzlarından henüz gerçek para geçmedi.
- TipBoxCoin ağı yenidir ve bilgi işlem gücü azdır. Daha çok gücü olan biri son blokları yeniden yazabilir.
- Testler ve ispatlar hataları gösterebilir ama hiç hata olmadığını gösteremez.

Bağımsız denetim henüz yapılmadı. O zamana kadar köprünün sınırları küçük kalır.

## Hata bildirmek için

Bir hata bulursan lütfen [info@tipboxcoin.net](mailto:info@tipboxcoin.net) adresine yaz ve yayımlamadan önce düzeltmemiz için bize zaman tanı. Şu anda ödül sözü veremiyoruz.

## Dosyalar

Bütün kaynaklar [github.com/boyut2000-blip/tipboxcoin](../contracts) adresindedir. Derleyici: Solidity 0.8.30, 200 çalıştırmaya göre iyileştirme, EVM sürümü Cancun. Köprünün adresleri: TipBoxCoin’deki kasa [0x69D323…643BE1](https://tipboxcoin.net/explorer/#/adres/0x69d323bfdd481f8bef8b09a1f8014a9181643be1), BNB Smart Chain’deki token [0xf8eCc1…A24347](https://repo.sourcify.dev/56/0xf8eCc15156DFEf6119ddd5cf7409518537A24347). İncelenen dosyaların SHA-256 özetleri:

| Dosya | SHA-256 |
|---|---|
| TipxBridge.sol | `0d1c24a26656a97344ee12aae66a41f01248292708a69715486536f2c44b28c7` |
| TipPools.sol | `72a5d3cccc5a5e8bf24f4916b1c20c3ad1e2209c9018f0064f30d763b1cc6017` |
| BahsisHavuzu.sol | `083ef30ac18fd7ca50da4499142934a2e16b73f31ef63a7ad81cf83f3ef4e4fb` |
| TipBox.sol | `6eea489829117b468740e9d200035a66ae6003e45792735d52933e1bcf3ff67c` |
| TokenFabrikasi.sol | `179d1d83404a1dbe34c8f16d548d68a07d895ccc24e452c226dcf2316390c9c6` |
| ReserveLock.sol | `17438fb76d2d7b3fe8a4ec91dc6e8d93d2301ee48ee5213950b6b22e55e9b820` |
