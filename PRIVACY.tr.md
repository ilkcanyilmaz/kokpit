# Kokpit’te gizlilik ve erişim

[English](PRIVACY.md)

## Terminal çıktısı

Yeni kurulumlarda **Ayarlar → Genel → Terminal sekmelerinin çıktısını sakla** kapalıdır. Önceden kaydedilmiş tercih korunur. Özellik açılırsa Kokpit, kabuk sekmelerinin son 1.500 satırını yerel düz metin dosyalarına yazar. Ekrana basılan parolalar ve erişim anahtarları bu metinde yer alabilir.

Sekmeyi kapatmak o sekmenin kaydını siler. Ayarı kapatmak Kokpit’in tüm terminal çıktılarını silmeyi dener. Silme başarısız olursa ayarlardan yeniden deneyebilirsin. Kabuk geçmişi, Claude Code konuşma dosyaları, yedekler ve açık terminalin belleği ayrı yönetilir.

Varsayılan çalışma alanı `~/Library/Application Support/Kokpit/` altındadır. `workspace.json` proje yolları, sekme bilgileri ve tarayıcı adresleri içerebilir. Kokpit çalışma alanını, `scrollback/` içindeki kayıtları ve telefon anahtarını yalnızca dosya sahibine okuma ve yazma izniyle kaydeder. Bu izinler aynı macOS kullanıcısı adına çalışan diğer süreçlere karşı koruma sağlamaz. Hata bildirirken bu dosyaları paylaşma.

Claude sekmeleri dahili tarayıcıya yalnızca bu Mac’i dinleyen bir sunucu üzerinden ulaşır. Sunucunun adresi ve her sekmenin ayrı anahtarı aynı dosya izniyle `run/shared/` içinde tutulur; böylece Claude’un arka plana aldığı konuşma, Kokpit yeniden açılınca bağlanabilir. Sekmeyi kapatmak anahtarını siler.

## Dosyalar paneli

Dosyalar panelinde düzenleyip kaydetmediğin metin, Kokpit kapansa da kaybolmasın diye çalışma alanının `drafts/` klasörüne düz metin olarak yedeklenir. `.env` gibi gizli dosyalar da buna dahildir. Yedek yalnızca dosya sahibine okuma ve yazma izniyle yazılır; dosyayı kaydedince ya da sekmeyi kaydetmeden kapatınca silinir.

Markdown önizlemesi internetteki görselleri sen **Yükle** deyince indirir. Claude'un dosya gösterme aracı dosyayı panelde açar, içeriğini Claude'a döndürmez.

## Güncellemeler

Kaynaktan derlenen Kokpit güncelleme denetlemez. İmzalı sürüm, güncellemeleri otomatik denetleyip denetlemeyeceğini ilk açılışlardan birinde sorar. İzin verirsen günde bir kez GitHub’daki `appcast.xml` dosyasını indirir. Bu istekte yalnızca Kokpit’in ve Sparkle’ın sürümü gider; sistem ve donanım bilgisi gönderilmez. Yeni sürüm, EdDSA imzası ve Developer ID imzası doğrulanınca, güncelleme penceresinde otomatik kurulumu seçmediysen senin onayınla kurulur. Tercihi **Ayarlar → Genel → Güncellemeler** altından değiştirebilirsin.

## Claude hesapları ve limitler

Yeni hesap klasörleri varsayılan olarak bağımsız oluşturulur. **Ayarlar → Hesaplar** altında paylaşımı açarsan listelenen dosya ve klasörler ana hesabın `~/.claude` dizinine sembolik bağlarla bağlanır. Örneğin ortak `settings.json` içindeki değişiklikler iki hesabı da etkiler. Önceden kurulmuş bağlantılar korunur.

**Canlı limit sorgusu** yeni kurulumlarda kapalıdır. Kapalıyken Kokpit son yerel ölçümü gösterir. Açarsan Claude Code üzerinden yaklaşık beş dakikada bir `/usage` çalıştırarak kullanım bilgilerini yeniler. Bu işlem internet bağlantısı kullanır.

## Claude tur geçmişi

**Ayarlar → Genel → Tur bazında dosya değişikliklerini kaydet** varsayılan olarak kapalıdır.
Açıldığında Kokpit, karşılaştırma ve geri alma için commit edilmemiş içerikleri projenin
yerel Git nesne deposuna yazabilir. Tur listesi uygulama kapanınca sıfırlanır. Git nesneleri
daha uzun süre kalabilir. Ayarı kapatmak yeni tur kayıtlarını durdurur.

Kokpit, .env dosyalarını ve yaygın anahtar dosyalarını görüntü dışında bırakır. Projeye
özel gizli dosyaları Git ile izlemeye alma ve .gitignore içine ekle.

## Tarayıcı ve çerezler

Kokpit’in tarayıcı verileri hesap başına ayrılır. Aynı hesabı kullanan projeler aynı WebKit verilerini paylaşır. Bir projenin tarayıcısını o projeye atanmış hesap belirler. Farklı hesapla açılan bir Claude sekmesi, Kokpit’in yerel tarayıcı araçları üzerinden proje tarayıcısını yönetemez. Bu denetim kabukta çalışan komutları yalıtmaz.

Claude'un tarayıcı araçları açık sayfayı senin oturumunla kullanır: okur, tıklar, yazar. Parola, tek kullanımlık kod ve kart alanlarının değeri araç çıktısında gizlenir; ekran görüntüsü ve sayfa metni süzülmez. Dosya yükleme aracı proje klasöründeki ve **Ayarlar → Tarayıcı** bölümünde eklediğin klasörlerdeki dosyaları sormadan yükler; başka bir klasördeki dosya için dosyayı ve siteyi göstererek sana sorar. Gizli dosyaları ve `~/Library` içindeki uygulama verilerini reddeder (iCloud Drive dosyaları sorulur). `Meta+v` tuşu sistem panosundaki metni sayfaya yapıştırır. İnceleme aracı her sitede sayfanın yapısını okur; çerezleri, sitenin sakladığı verileri ve gizli alanları döndürmez. JavaScript aracı localhost dışında başta kapalıdır; **Ayarlar → Tarayıcı** bölümünde açarsan Claude, oturum açtığın sitelerde senin adına istek gönderebilir ve sitenin sakladığı verileri okuyabilir.

Tarayıcıdan inen dosyalar İndirilenler klasörüne kaydedilir. İnerken macOS'in geçici klasöründe dururlar; Kokpit indirme sürerken kapanırsa yarım dosya orada kalabilir. Claude da bir bağlantıya tıklayarak dosya indirebilir ve dosyanın yolunu görür. İnen dosya macOS'in internetten geldiğini belirten işaretini taşır.

Claude'un cihaz araçları yan paneldeki iOS simülatörünün ya da Android emülatörünün ekranını görür, dokunur ve yazar. Ekran görüntüsündeki kişisel bilgiler süzülmez. Yazılan metin cihazın panosundan geçebilir. Cihaz sekmesindeki **Durdur** düğmesi bu erişimi o projedeki Claude için kapatır. Bu araçlar yalnızca projede açık olan cihazlara dokunur.

**Ayarlar → Tarayıcı** bölümünde hedef hesabı ve siteleri kontrol et. Site seçimi alt alan adlarını gruplayabilir. Aktarılan çerezler oturum açma yetkisi verebilir. Chrome aktarımı sırasında geçici bir veritabanı kopyası oluşturulur ve işlem sonunda silinmeye çalışılır. macOS, Chrome klasörünü Kokpit'e ancak sen seçince açar; bu izin yalnızca çerezleri değil klasörün tamamını kapsar, Kokpit kapanınca da sürer ve terminal komutları için de geçerlidir. Safari için Tam Disk Erişimi verirsen bu izin terminal komutlarını da etkileyebilir. Aktarımdan sonra gerekmiyorsa izni kaldır.

**Aktarılanları sil** yeni aktarımlarda alan adı, yol ve çerez adı eşleşen kayıtları siler. Aynı kimlikle yenilenen çerez de silinir. Eski sürümlerde yalnızca site adları kaydedildiği için onayda belirtilen eski sitelerdeki tüm çerezler silinir. Bu işlem kaynak tarayıcıyı, diğer hesapları veya sitelerin yerel depolamasını temizlemez. Oturumu kesin olarak sonlandırmak için ilgili hizmetten çıkış yap.

Hesabı kaldırırken **Tarayıcı verilerini temizle ve kaldır** seçeneği o hesabın
Kokpit çerezlerini ve site verilerini temizler. Claude hesap klasörü ve kaynak
tarayıcıdaki veriler korunur.

## Telefondan erişim

Erişim varsayılan olarak kapalıdır. Açıldığında eşleşen telefon tüm projeleri, terminal çıktılarını ve konuşmaları görebilir, terminalde komut çalıştırabilir. Erişimi yalnızca güvendiğin cihazlara ver.

- Mac’te çalışan Tailscale ve komut satırı aracı gerekir. Kokpit yerel Tailscale durumunu etkin tünel adresiyle karşılaştırır. Doğrulama sağlanamazsa dinleme ve çıktı yakalama durur. Ağ durumu yaklaşık 10 saniyede bir denetlenir.
- Bu sürümde telefon ve Mac, Tailscale üzerinden eşleştirme anahtarından türetilen bir anahtarla TLS kullanır. Önce Mac, sonra iPhone uygulamasını güncelle. Önceki sürümün şifresiz WebSocket bağlantısı desteklenmez.
- Erişim açıkken doğrulanan bağlantı adresinde sunucu çalıştığı sürece, telefon bağlı olmasa da terminal akışı için geçici dosyalar ve bellekte sekme başına son 384 KiB tutulabilir. Bu işlem terminal çıktısını saklama tercihinden bağımsızdır. Uygulama beklenmedik şekilde kapanırsa geçici dosyalar bir sonraki açılışa kadar kalabilir.
- Eşleştirme kodu bir paroladır. QR kodunu tercih et. Bağlantıyı panoya kopyalarsan başka uygulamalar ve pano yöneticileri okuyabilir. Kokpit açık kaldığı sürece pano değişmediyse 60 saniye sonra temizlenir. Kodun kendisi geçerliliğini korur.
- Mac anahtarı `remote-token` dosyasında tutar. iPhone’da yeni eşleştirmeler yalnızca cihaz kilidi açıkken erişilebilen Anahtar Zinciri kaydına yazılır.
- **Ayarlar → Uzaktan erişim** üzerinden erişimi kapatmak bağlantıları keser ve anahtarı korur. Telefon kaybolduysa veya kod paylaşıldıysa **Eşleştirmeyi sıfırla** ile tüm eski eşleştirmeleri iptal et. Yeni anahtar kaydedilemezse erişim kapalı kalır. Hata giderildikten sonra yeniden sıfırla.
- **Kodsuz eşleştirme** varsayılan olarak kapalıdır. Açıkken Mac, telefon bağlantı kapısının bir üstündeki kapıda (varsayılan 47616) yalnızca Tailscale adresinden eşleştirme isteği dinler. Her istek Mac’te sorulur ve yalnızca onaylanınca anahtar gönderilir. Onaylanmayan cihaz bir dakika yeniden soramaz. Anahtar, iki ucun geçici X25519 anahtarlarından türetilen sırla şifrelenir. Mac ayrıca adını ve Tailscale adresini bağlı olduğu yerel ağda Bonjour ile duyurur; aynı ağdaki herkes bunu görebilir.
- **Başka Mac'lerdeki Kokpit'e bağlan** (Ayarlar → Uzaktan erişim) varsayılan olarak kapalıdır. Açıkken bu Mac, eşleştiği Mac'lerdeki Kokpit'e telefonla aynı yoldan (Tailscale, TLS) bağlanır; o Mac'teki projeleri, terminal çıktılarını ve değişiklikleri görebilir, terminale yazabilir. Eşleştirme anahtarları `remote-macs` dosyasında yalnızca dosya sahibinin okuyabileceği izinle tutulur. Syncthing durumu açıksa Kokpit bu Mac'teki Syncthing'in ayar dosyasından arayüz anahtarını okur ve yalnızca yerel adresine sorar.
- iPhone paylaşım eklentisi eşleştirme anahtarlarını uygulamayla ortak Anahtar Zinciri grubundan okur. Mac’e o an gönderilemeyen görseller uygulamanın ortak klasöründe (App Group) bekler; gönderilince, sen silince ya da o Mac’in eşleştirmesini kaldırınca silinir. Paylaşılan görseller Mac’te geçici klasöre (`kokpit-birakilan`) kaydedilir. Açık Claude sekmelerinin proje adı ve başlığı paylaşım menüsü önerisi olarak iOS’a bildirilir; sekme kapanınca, uygulama o sırada kapalıysa Mac’e ilk bağlandığında öneri silinir.
