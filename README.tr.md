<p align="center">
  <img src="Kokpit/Assets.xcassets/AppIcon.appiconset/icon_128.png" width="84" alt="">
</p>

<h1 align="center">Kokpit</h1>

<p align="center">
  <strong>Claude Code ile kod yaz, Git farkını incele ve uygulamayı aynı pencerede dene.<br>Masadan kalktığında Claude’a iPhone’dan yanıt ver.</strong>
</p>

<p align="center">
  <a href="#macos-kurulumu">Kurulum</a> ·
  <a href="#patika">12 saniyelik tanıtım</a> ·
  <a href="#iphoneda">iPhone uygulaması</a> ·
  <a href="README.md">English</a> ·
  <a href="docs/releases/v0.1.0.md#turkce">Sürüm notları</a>
</p>

[![Kokpit’te Claude Code oturumu ve yanında Patika uygulamasının yerel önizlemesi](docs/media/browser.png)](docs/media/browser.png)

**macOS 26+** · **iOS 26+ (deneysel)** · **SwiftUI** · **Türkçe arayüz** · **MIT**

Kokpit, terminal ve Claude Code sekmelerini proje bazında düzenler. Bir sekmede
geliştirme sunucusu çalışırken diğerinde Claude’a bir görev verebilirsin.
Değişen satırları Git panelinde inceleyip sonucu dahili tarayıcıda görürsün.
Terminal ve Git araçlarını Claude hesabı olmadan da kullanabilirsin.

## Patika

Kurgu yürüyüş uygulaması Patika’daki rota kartına yükselti bilgisi ve kaydetme
düğmesi ekliyoruz. Önce kod farkına bakıyor, ardından testleri ikinci terminalde
çalıştırıp kartın son halini tarayıcıda açıyoruz.

![Kokpit’te bir istek yazılıyor, değişen satırlar inceleniyor, testler çalıştırılıyor ve rota kartı tarayıcıda açılıyor.](docs/media/kokpit.gif)

*Çekimler ayrı bir Kokpit kopyasında yapıldı. Projeler, hesaplar, kullanım
oranları ve terminal çıktıları tanıtım için hazırlandı. Git farkı ve yerel
web sayfası bu örnek projeye ait.*

| [![Yan yana terminaller](docs/media/split.png)](docs/media/split.png) | [![Git farkı](docs/media/changes.png)](docs/media/changes.png) | [![Dal ve commit geçmişi](docs/media/history.png)](docs/media/history.png) |
| --- | --- | --- |
| **Yan yana** · <kbd>⌘</kbd> <kbd>&#92;</kbd><br>Testleri konuşmanın yanında izle. | **Değişiklikler** · **⌘D**<br>Tek bir turda değişen satırlara bak. | **Geçmiş** · **⌘Y**<br>Bir dalı ve commit ayrıntılarını incele. |

- **Paralel çalış.** **⇧⌘T** ile yeni görev için ayrı bir Git çalışma kopyası aç. **⌘K** ile açık sekmelerde, eski konuşmalarda ve kayıtlı istemlerde ara.
- **Hesapları ayır.** Projeye varsayılan bir Claude hesabı ata. Aynı projede farklı bir hesapla sekme açıp hesapları renklerinden ayırt edebilirsin.
- **Önizlemeyi paylaş.** **⌘B** ile tarayıcıyı aç. Bir sayfa öğesini seçip Claude’a gönder. İstediğin anda tarayıcının kontrolünü geri al.
- **Telefonda dene.** Yan panelde **+** ile iOS simülatörünü ya da Android emülatörünü aç. **Çalıştır** projenin kendi komutunu çalıştırır; Claude cihazda dokunabilir, yazabilir ve ekran görüntüsü alabilir. iOS için Xcode, Android için sanal cihazı olan Android Studio gerekir.
- **Kaldığın yere dön.** Proje sekmelerini yeniden açıp Claude konuşmalarını sürdürebilirsin. Kabuk sekmeleri yeni bir süreç başlatır. İsteğe bağlı kayıt, eski çıktıyı salt okunur olarak gösterir.

<a id="iphoneda"></a>

## iPhone’da

**Deneysel** iPhone uygulaması, Mac’teki Kokpit’e kendi Tailscale ağın
üzerinden bağlanır. Claude Mac’te çalışmaya devam eder. Telefon ne yaptığını
gösterir ve bir şey sorduğunda yanıt vermeni sağlar.

| [![Projelere göre gruplanmış sekmeler ve durumları](docs/media/iphone-sessions.png)](docs/media/iphone-sessions.png) | [![Araç çağrıları ve test sonucuyla bir Claude konuşması](docs/media/iphone-chat.png)](docs/media/iphone-chat.png) | [![Claude derleme komutu için izin istiyor](docs/media/iphone-question.png)](docs/media/iphone-question.png) | [![Test çıktısı akan canlı terminal](docs/media/iphone-terminal.png)](docs/media/iphone-terminal.png) |
| --- | --- | --- | --- |
| **Sekmeler**<br>Hangi sekme çalışıyor, bekliyor, bitti. | **Konuşma**<br>Yanıtları ve araç çağrılarını canlı izle. | **Sorular**<br>Bir komutu onayla ya da seçenek seç. | **Terminal**<br>Çıktıyı izle, tuş gönder. |

- **Gelişmeleri kaçırma.** Sekmeleri *bekleyen*, *çalışan* ya da *biten* diye süz. Bir sekmeyi açıp konuşmayı canlı izle.
- **Masaya dönmeden yanıtla.** İzin istekleri ve çoktan seçmeli sorular kart olarak gelir. Seçimin doğrudan Mac’e gider.
- **Sonraki istemi gönder.** İstemini yaz ya da Claude’un önerdiğini gönder. Sonraki tur için modeli veya eforu değiştir.
- **Terminali kullan.** Kabuk sekmeleri canlı akar. Ok, Esc, Tab ve Ctrl-C tuşları klavyenin üstündedir. Mac’teki sekme telefona sığacak şekilde daralabilir.
- **Limitlerine bak.** Her Claude hesabının kullanımı, Mac’te ölçüldüğü haliyle.

*Görseller, yalnızca Debug derlemesindeki demo kipinde kurgu proje ve
hesaplarla alındı. Bkz. [iPhone kurulumu](#iphone-kurulumu).*

## macOS kurulumu

macOS 26 veya üzeri, macOS 26 SDK’sını ya da daha yenisini içeren tam Xcode,
Git ve XcodeGen gerekir. Xcode’u bir kez açıp araçların kurulumunu tamamla.
Terminal ve Git için ücretli geliştirici hesabına veya Claude’a ihtiyacın yok.

Depoyu klonla ya da kaynak arşivini aç. XcodeGen kurulu değilse
`brew install xcodegen` çalıştır. Ardından depo kökünde şu komutları çalıştır.

```sh
./setup.sh
open Kokpit.xcodeproj
```

1. **Kokpit** şemasını ve **My Mac** hedefini seç. **⌘B** ile derle.
2. Xcode **SwiftTermBuildInfoPlugin** için onay isterse derleme uyarısını aç.
   [Eklentiyi ve kod üreticisini](README.md#dependency-review) incele. Sürüme
   güveniyorsan eklentiyi etkinleştirip tekrar derle.
3. **⌘R** ile başlat. **⌘O** ile bir proje klasörü, **⌥⌘T** ile terminal aç.
   Claude Code kuruluysa **⌘T** ile Claude oturumu başlatabilirsin.

Mac testleri için `./setup.sh --test` çalıştır. Betik geçici bir kullanıcı
klasörü ve çalışma alanı oluşturur. Uygulamayı Xcode’dan normal başlatmak
mevcut Kokpit verilerini kullanabilir.

<a id="gorev-sayaci"></a>

## İlk deneme

Depo kökünde `./Examples/create-demo.sh` çalıştır. Betik geçici bir Git deposu
oluşturup yolunu yazdırır. İlk commit için kurgu bir kimlik kullanır. Bu küçük
görev sayacı, görsellerdeki Patika projesinden bağımsızdır.

1. Kokpit’te **⌘O** ve ardından **⇧⌘G** tuşlarına bas. Yazdırılan yolu yapıştırıp klasörü aç.
2. **⌥⌘T** ile terminal aç. `./count.sh` komutu iki açık görev için `2` yazdırır.
3. `printf '%s\n' '[ ] Write a test' >> tasks.txt` komutunu bir kez çalıştır.
   `./count.sh` artık `3` yazdırır.
4. **⌘D** ile **Değişiklikler** panelini açıp `tasks.txt` dosyasını seç.
   Eklenen tek satırı terminalde `git diff -- tasks.txt` ile karşılaştır.
5. Claude Code kuruluysa ve giriş yaptıysan **⌘T** ile bir oturum açıp
   “Dosyaları değiştirmeden count.sh görevleri nasıl sayıyor, açıkla” diye
   sorabilirsin. Bu istek hesabının limitinden düşebilir.

Bitince örneği kenar çubuğundan kaldırıp geçici klasörü Finder’dan silebilirsin.
Her çalıştırmada yeni bir örnek oluşturulur.

## Kendi projelerini açmadan önce

Yeni kurulumlarda terminal kaydı, yeni hesapla ayar paylaşımı, canlı limit
sorgusu ve telefondan erişim kapalıdır. Aynı hesabı kullanan projeler tarayıcı
verilerini paylaşır. Çerez aktarımı, Claude’a oturum açtığın sitelerde işlem
yapma yetkisi verebilir. [Verilerin nerede saklandığını ve nasıl silindiğini incele.](PRIVACY.md)

iPhone uygulaması Mac’te komut çalıştırabilir. Telefondan erişimi açana kadar
kapalı kalır.

<a id="iphone-kurulumu"></a>

## iPhone kurulumu

Uygulama **deneysel**. Eşleştirme ve Mac yeniden başladıktan sonra yeniden
bağlanma iPhone 16 Pro’da denendi. Ağ kopması ve Mac’in uyuması henüz tam
denenmedi. Beta sürümünü [TestFlight](https://testflight.apple.com/join/57TTeSfM)
üzerinden kurabilir ya da aşağıda anlatıldığı gibi kendin derleyebilirsin.
TestFlight’taki adı **Kokpit Remote**.

Telefon uygulaması tek başına çalışmaz: Mac’te çalışan Kokpit’i yönetir.
Kurmadan önce macOS 26 veya üzerini çalıştıran bir Mac’e
[macOS kurulumundaki](#macos-kurulumu) Mac uygulamasını kur. Mac uygulaması
kaynak koddan derlenir; indirilebilir sürümü yok. Mac’in yoksa eşleştirme
ekranındaki **Mac’in yok mu? Demoyu dene** düğmesiyle uygulamayı örnek
oturumlarla deneyebilirsin.

**Gerekenler**

- [macOS kurulumundaki](#macos-kurulumu) Mac uygulaması, aynı Mac’te çalışır halde.
- iOS 26 SDK’lı Xcode, [Go](https://go.dev/dl) 1.27.4 veya üzeri ve iOS 26
  ya da üzerini çalıştıran bir iPhone. Kendi telefonuna kurmak için ücretsiz
  Apple ID yeterli, ama uygulama 7 gün sonra açılmaz ve yeniden kurman gerekir.
- Mac’te komut satırı aracıyla birlikte [Tailscale](https://tailscale.com).
  Telefon aynı ağa Tailscale uygulamasıyla ya da Kokpit’in içindeki
  Tailscale ile katılır.

**Derle ve kur**

1. Gömülü Tailscale çatısını bir kez derle. Sabitlenmiş bir
   [libtailscale](https://github.com/tailscale/libtailscale) sürümünden üretilir
   ve depoya girmez.

   ```sh
   ./Scripts/build-tailscalekit.sh
   ./setup.sh
   open Kokpit.xcodeproj
   ```

2. **KokpitMobile** şemasını ve iPhone’unu seç. Hedefin **Signing &
   Capabilities** bölümünde ekibini seç. Xcode paket kimliğinin alındığını
   söylerse kendine ait bir kimlik yaz, örneğin `com.adin.kokpit`.
   `./setup.sh` yeniden çalışınca bu seçimler sıfırlanır.
3. **⌘R** ile çalıştır. iOS isterse telefonda **Ayarlar → Genel → VPN ve
   Aygıt Yönetimi** altından geliştirici profiline güven.

**Eşleştir**

1. Mac’te **Kokpit → Ayarlar → Telefon** bölümünü açıp **Telefondan erişime
   izin ver** seçeneğini aç. Kokpit yalnızca Mac’in Tailscale adresini dinler.
2. **Eşleştirme kodunu göster**’i seç. Telefonda **QR kodunu tara**’ya dokunup
   kodu tara. Kamera yoksa Mac’te eşleştirme bağlantısını kopyalayıp telefonda
   **Bağlantıyla eşleştir** bölümüne yapıştır.
3. Telefon anahtarı Anahtar Zinciri’nde saklar ve kendiliğinden yeniden
   bağlanır. Telefonu kaybedersen Mac’te **Eşleştirmeyi sıfırla…** seç.

Kodu gören ve Tailscale ağına erişebilen biri Mac’ini yönetebilir; kodu
paylaşma. Bağlantı iki tarafta aynı sürümü istediği için Mac ve iPhone
uygulamalarını birlikte güncelle.

Arayüzü Mac olmadan denemek için Debug derlemesini simülatörde `-demo`
başlatma parametresiyle çalıştır (**Product → Scheme → Edit Scheme →
Arguments**). Kurgu projeler gösterir ve hiçbir yere bir şey göndermez.

## Katkı ve güvenlik

Hata bildirirken sürüm, işletim sistemi ve kurgu verilerle tekrarlama adımlarını
ekle. Terminal geçmişi, hesap bilgileri, çerez veya eşleştirme kodu paylaşma.

[Katkı rehberi](CONTRIBUTING.md) · [Özel güvenlik bildirimi](SECURITY.md) · [Bağımlılık incelemesi](README.md#dependency-review) · [MIT](LICENSE) · [Üçüncü taraf lisansları](THIRD_PARTY_NOTICES) · [Yol haritası](ROADMAP.md) · [Davranış kuralları](CODE_OF_CONDUCT.md)
