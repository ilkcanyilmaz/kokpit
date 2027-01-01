<p align="center">
  <img src="Kokpit/Assets.xcassets/AppIcon.appiconset/icon_128.png" width="84" alt="">
</p>

<h1 align="center">Kokpit</h1>

<p align="center">
  <strong>Claude Code ile kod yaz, Git farkını incele ve uygulamayı aynı pencerede dene.<br>Masadan kalktığında Claude’a iPhone’dan yanıt ver.</strong>
</p>

<p align="center">
  <a href="https://github.com/ilkcanyilmaz/kokpit/releases/latest"><strong>Mac için indir</strong></a> ·
  <a href="#kaynaktan-derleme">Kaynaktan derle</a> ·
  <a href="#patika">12 saniyelik tanıtım</a> ·
  <a href="#iphoneda">iPhone uygulaması</a> ·
  <a href="README.md">English</a> ·
  <a href="docs/releases/v0.4.0.md#turkce">Sürüm notları</a>
</p>

[![Kokpit’te Claude Code oturumu ve yanında Patika uygulamasının yerel önizlemesi](docs/media/browser.png)](docs/media/browser.png)

**macOS 26+** · **iOS 26+ (deneysel)** · **SwiftUI** · **Türkçe ve İngilizce arayüz** · **MIT**

Kokpit, terminal ve Claude Code sekmelerini proje bazında düzenler. Yanlarındaki
panelde Git farkı, dosyaların, tarayıcı, telefon simülatörü ya da başka bir
terminal durur. Claude’a bir görev verip değişen satırları inceler, sonucu aynı
pencerede görürsün. Terminal, dosya ve Git araçlarını Claude hesabı olmadan da
kullanabilirsin.

## Patika

Kurgu yürüyüş uygulaması Patika’daki rota kartına yükselti bilgisi ve kaydetme
düğmesi ekliyoruz. Önce kod farkına bakıyor, ardından testleri yan panelde
çalıştırıp kartın son halini tarayıcıda açıyoruz.

![Kokpit’te bir istek yazılıyor, değişen satırlar inceleniyor, testler çalıştırılıyor ve rota kartı tarayıcıda açılıyor.](docs/media/kokpit.gif)

*Çekimler ayrı bir Kokpit kopyasında yapıldı. Projeler, hesaplar, kullanım
oranları ve terminal çıktıları tanıtım için hazırlandı. Git farkı ve yerel
web sayfası bu örnek projeye ait.*

| [![Yan panelde dosya listesi ve değişen satırlar](docs/media/changes.png)](docs/media/changes.png) | [![Yan panelde dosya ağacı ve kod editörü](docs/media/files.png)](docs/media/files.png) |
| --- | --- |
| **Değişiklikler** · <kbd>⌘</kbd> <kbd>D</kbd><br>Son commit’ten beri, bütün dalda ya da tek bir Claude turunda değişenleri dosya dosya incele. | **Dosyalar** · <kbd>⌘</kbd> <kbd>E</kbd><br>Kodu pencereden çıkmadan oku ve düzenle; değişen satırlar işaretlidir. |
| [![Claude Code’un yanında test sonuçları olan terminal](docs/media/split.png)](docs/media/split.png) | [![Branch listesi, commit grafiği ve commit edilmemiş dosyalar](docs/media/history.png)](docs/media/history.png) |
| **Yan yana** · <kbd>⌘</kbd> <kbd>&#92;</kbd><br>Testleri konuşmanın yanında izle. | **Git** · <kbd>⌘</kbd> <kbd>Y</kbd><br>Bir branch’i izle, commit ayrıntılarına bak ya da sağ tıklayıp pull, push ve merge yap. |

- **Paralel çalış.** **⇧⌘T** ile yeni görev için ayrı bir Git çalışma kopyası aç. **⌘K** ile açık sekmelerde, eski konuşmalarda ve kayıtlı istemlerde ara. Dosya ve görselleri doğrudan terminale bırak.
- **Branch’leri yönet.** **⌘Y** ile Git alanını aç; bir branch’e sağ tıklayıp checkout, pull, push, merge ya da rebase yap. **Push…**, bir şey göndermeden önce gidecek commit’leri ve dosyaları listeler. Force push yoktur.
- **Hesapları ayır.** Projeye varsayılan bir Claude hesabı ata. Aynı projede farklı bir hesapla sekme açıp hesapları renklerinden ayırt edebilirsin.
- **Dosyaları oku ve düzenle.** **⌘E** ile dosya panelini aç, **⌘P** ile dosyayı adından bul, **⇧⌘F** ile projede ara. Kod renklendirilir, Markdown biçimli görünür. Düzenlediğin dosyayı Claude değiştirirse sen seçene kadar hiçbir şey ezilmez.
- **Önizlemeyi paylaş.** **⌘B** ile tarayıcıyı aç. Bir sayfa öğesini seçip Claude’a gönder. Claude sayfada kendisi de tıklayıp yazabilir ve sonucu kontrol edebilir. İstediğin anda tarayıcının kontrolünü geri al.
- **Telefonda dene.** Yan panelde **+** ile iOS simülatörlerini ve Android emülatörlerini aç; her biri kendi sekmesinde durur. **Çalıştır** projenin kendi komutunu çalıştırır; Claude cihazda dokunabilir, yazabilir ve ekran görüntüsü alabilir. iOS için Xcode, Android için sanal cihazı olan Android Studio gerekir.
- **Kaldığın yere dön.** Proje sekmelerini yeniden açıp Claude konuşmalarını sürdürebilirsin. Kabuk sekmeleri yeni bir süreç başlatır. İsteğe bağlı kayıt, eski çıktıyı salt okunur olarak gösterir.
- **Başka Mac’teki projeleri aç.** Başka bir Mac’teki projeyi kenar çubuğuna ekle. Sekmeleri o Mac’te çalışır; terminali burada görür, buradan yazarsın. İki Mac’te de Kokpit kurulu olmalı ve ikisi aynı Tailscale ağında bulunmalı. **Ayarlar → Uzaktan erişim** bölümünden açılır, başta kapalıdır.
- **Kısayollarını seç.** Kokpit’in kısayollarını **Ayarlar → Kısayollar** bölümünden değiştir ya da onu her uygulamadan gösterip gizleyen bir kısayol belirle.
- **Eklenti ekle.** Eklenti; alt çubukta durumunu, satır ve düğmelerden oluşan bir paneli ve **⌘K** komutlarını gösteren ayrı bir programdır. **Ayarlar → Eklentiler** bölümünden açılır. Yazmak için [docs/EXTENSIONS.md](docs/EXTENSIONS.md) sayfasına (İngilizce) bak.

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
- **Hesap değiştir.** Projenin yanındaki hesap adına dokunup başka hesaba geç. Açık Claude sekmeleri konuşmasıyla birlikte geçebilir ya da yeni konuşmayla başlayabilir.
- **Ekran görüntüsü paylaş.** **Paylaş → Kokpit** ile bir görseli Mac’teki sekmenin istemine ekle. Açık Claude sekmeleri paylaşım menüsünde öneri olarak çıkar.
- **Birden çok Mac eşleştir.** Başlıktan aralarında geçiş yap. Aynı Wi-Fi’deki ya da Tailscale ağındaki Mac’ler, Mac’te izin verdikten sonra QR kodu olmadan da eşleşir.

*Görseller, uygulamadaki demo kipinde kurgu proje ve hesaplarla alındı. Bkz. [iPhone kurulumu](#iphone-kurulumu).*

## macOS kurulumu

macOS 26 veya üzerini çalıştıran bir Mac gerekir.

1. [Son sürümden](https://github.com/ilkcanyilmaz/kokpit/releases/latest) DMG dosyasını indir.
2. Dosyayı açıp **Kokpit**’i **Uygulamalar** klasörüne sürükle.
3. Kokpit’i aç ve **⌘O** ile bir proje klasörü seç. **⌥⌘T** terminal açar.
   **⌘T** Claude Code’u başlatır; onu ayrıca kurup giriş yapman gerekir.

Uygulama imzalı ve Apple tarafından onaylı (notarized). İzin verirsen günde bir
kez güncelleme denetler; **Kokpit → Güncellemeleri Denetle…** ile kendin de
bakabilirsin. Git özellikleri için Apple’ın komut satırı araçları gerekir
(`xcode-select --install`).

Kokpit sistem dilini izler: Mac’in Türkçeyse Türkçe, değilse İngilizce açılır.
Dili **Ayarlar → Genel → Dil** bölümünden kendin de seçebilirsin. 0.2.0 sürümü
yalnızca Türkçedir.

<a id="kaynaktan-derleme"></a>

## Kaynaktan derleme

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
kurulu Kokpit’le aynı verileri kullanır. Kaynaktan derlenen uygulama güncelleme
denetlemez.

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
yapma yetkisi verebilir. [Verilerin nerede saklandığını ve nasıl silindiğini incele.](PRIVACY.tr.md)

iPhone uygulaması Mac’te komut çalıştırabilir. Telefondan erişimi açana kadar
kapalı kalır.

<a id="iphone-kurulumu"></a>

## iPhone kurulumu

Uygulama **deneysel**. Eşleştirme ve Mac yeniden başladıktan sonra yeniden
bağlanma iPhone 16 Pro’da denendi. Ağ kopması ve Mac’in uyuması henüz tam
denenmedi. Beta sürümünü [TestFlight](https://testflight.apple.com/join/57TTeSfM)
üzerinden kurabilir ya da aşağıda anlatıldığı gibi kendin derleyebilirsin.
TestFlight’taki adı **Kokpit Remote**.

Uygulama Türkçe iPhone’da Türkçe, diğerlerinde İngilizce açılır. Dili iPhone’un
ayarlarında, uygulamanın **Dil** bölümünden değiştirebilirsin; paylaşım sayfası
her zaman iPhone’un dilini izler. 0.3.0’dan önceki sürümler yalnızca Türkçedir.

Telefon uygulaması tek başına çalışmaz: Mac’te çalışan Kokpit’i yönetir.
Kurmadan önce macOS 26 veya üzerini çalıştıran bir Mac’e
[Mac uygulamasını kur](#macos-kurulumu). Mac’in yoksa eşleştirme
ekranındaki **Mac’in yok mu? Demoyu dene** düğmesiyle uygulamayı örnek
oturumlarla deneyebilirsin.

**Gerekenler**

- Mac’inde çalışan [Mac uygulaması](#macos-kurulumu).
- TestFlight yerine telefon uygulamasını kendin derleyeceksen: iOS 26 SDK’lı Xcode, [Go](https://go.dev/dl) 1.27.4 veya üzeri ve iOS 26
  ya da üzerini çalıştıran bir iPhone. Kendi telefonuna kurmak için ücretsiz
  Apple ID yeterli, ama uygulama 7 gün sonra açılmaz ve yeniden kurman gerekir.
- Mac’te komut satırı aracıyla birlikte [Tailscale](https://tailscale.com).
  Telefon aynı ağa Tailscale uygulamasıyla ya da Kokpit’in içindeki
  Tailscale ile katılır.

**Derle ve kur** (TestFlight kullanıyorsan atla)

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
   söylerse hedefin `KOKPIT_APP_ID` derleme ayarına kendi kimliğini yaz,
   örneğin `com.adin.kokpit`. Paylaşım eklentisi ve uygulama grubu
   (`group.<KOKPIT_APP_ID>`) bunu izler.
   `./setup.sh` yeniden çalışınca bu seçimler sıfırlanır.
3. **⌘R** ile çalıştır. iOS isterse telefonda **Ayarlar → Genel → VPN ve
   Aygıt Yönetimi** altından geliştirici profiline güven.

**Eşleştir**

1. Mac’te **Kokpit → Ayarlar → Uzaktan erişim** bölümünü açıp **Telefon ve
   Mac'lerden erişime izin ver** seçeneğini aç. Kokpit yalnızca Mac’in Tailscale
   adresini dinler.
2. **Eşleştirme kodunu göster**’i seç. Telefonda **QR kodunu tara**’ya dokunup
   kodu tara. Kamera yoksa Mac’te eşleştirme bağlantısını kopyalayıp telefonda
   **Bağlantıyla eşleştir** bölümüne yapıştır.
3. Telefon anahtarı Anahtar Zinciri’nde saklar ve kendiliğinden yeniden
   bağlanır. Telefonu kaybedersen Mac’te **Eşleştirmeyi sıfırla…** seç.

Kodsuz eşleştirmek için Mac’te **Telefon kodsuz eşleştirme isteyebilsin**
seçeneğini de aç. Telefon o Mac’i **Ağdaki Mac’ler** altında listeler: aynı
Wi-Fi’de, Kokpit’in içindeki Tailscale üzerinden ya da eşleşmiş başka bir Mac
aracılığıyla. Mac’e dokun ve Mac’te açılan pencerede **İzin Ver**’i seç. Yeni
Mac’leri sekme listesinin üstündeki Mac adından ekleyebilirsin.

Kodu gören ve Tailscale ağına erişebilen biri Mac’ini yönetebilir; kodu
paylaşma. Önce Mac uygulamasını, sonra iPhone uygulamasını güncelle: yeni Mac
eski telefon uygulamasını kabul eder, tersi çalışmaz. İngilizcesi olmayan Mac
uygulaması telefona iletilerini Türkçe gönderir.

**Telefondan uyanık tutma ve uyutma**

Telefondaki menü Mac’in **Hep uyanık** ayarını gösterir ve **Mac'i uyut…**
seçeneğini içerir. Uyutmak ek kurulum istemez, ama yalnızca Hep uyanık
kapalıyken çalışır. Hep uyanık’ı değiştirmek yönetici izni ister: Mac’te Kokpit
parolanı sorar, telefon soramaz ve uyarı gösterir. Telefondan da değiştirmek
için yalnızca şu iki komuta parolasız izin verebilirsin:

```sh
sudo visudo -f /etc/sudoers.d/kokpit-keep-awake
```

`yourname` yerine macOS kısa kullanıcı adını (`id -un`) yazarak şu satırı ekle:

```text
yourname ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

Geri almak için `sudo rm /etc/sudoers.d/kokpit-keep-awake` çalıştır.

Arayüzü Mac olmadan denemek için ilk ekrandaki **Mac’in yok mu? Demoyu dene**
düğmesine dokun. Simülatörde `-demo` başlatma parametresini de kullanabilirsin
(**Product → Scheme → Edit Scheme → Arguments**). Demo kurgu projeler gösterir
ve hiçbir yere bir şey göndermez.

## Katkı ve güvenlik

Hata bildirirken sürüm, işletim sistemi ve kurgu verilerle tekrarlama adımlarını
ekle. Terminal geçmişi, hesap bilgileri, çerez veya eşleştirme kodu paylaşma.

[Katkı rehberi](CONTRIBUTING.md) · [Özel güvenlik bildirimi](SECURITY.md) · [Bağımlılık incelemesi](README.md#dependency-review) · [MIT](LICENSE) · [Üçüncü taraf lisansları](THIRD_PARTY_NOTICES) · [Yol haritası](ROADMAP.md) · [Davranış kuralları](CODE_OF_CONDUCT.md)
