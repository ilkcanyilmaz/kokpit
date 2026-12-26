/// Yardım penceresinin metni. Yeni bir özellik eklenince ilgili konu burada güncellenir.
enum HelpContent {
    static let topics: [HelpTopic] = [
        HelpTopic(
            id: "baslangic", title: "Başlarken", symbol: "sparkles",
            intro: "Kokpit, Claude Code için bir terminal uygulamasıdır: projelerini, Claude oturumlarını, hesaplarını, değişikliklerini ve bir tarayıcıyı tek pencerede toplar.",
            sections: [
                .init(title: "İlk adımlar", items: [
                    "**Proje ekle.** Kenar çubuğundaki + düğmesiyle ya da ⌘O ile bir klasör seç. Sekmeler o klasörde açılır.",
                    "**Claude oturumu aç.** ⌘T yeni bir Claude sekmesi açar; Claude Code o klasörde başlar.",
                    "**Terminal aç.** ⌥⌘T düz bir kabuk sekmesi açar: sunucu çalıştırmak, komut denemek için.",
                    "**Her şeye ⌘K ile ulaş.** Komut paleti açık sekmeleri, geçmiş konuşmaları, komutları ve kayıtlı istemleri tek yerden arar.",
                ]),
                .init(title: "Pencerenin bölümleri", items: [
                    "**Kenar çubuğu:** Genel bakış, projeler ve sekmeleri, altta hesapların kullanım kartı.",
                    "**Sekme çubuğu:** seçili projenin sekmeleri. Üstündeki satırda projenin adı, hesap seçici ve arama durur.",
                    "**Yan panel:** terminalin sağında açık gelir. Değişiklikler (⌘D), Dosyalar (⌘E), Tarayıcı (⌘B), iOS simülatörü (⇧⌘I), Android emülatörü (⇧⌘A), Tasarım (⇧⌘E) ve terminaller burada sekme olarak durur.",
                    "**Git alanı** (⌘Y) pencerenin altında açılır: dallar, commit'ler ve commit etme.",
                    "**Alt çubuk:** solda Git, dal, commit edilmemiş dosya sayısı, Çek ve Gönder; sağda model, efor, hesap ve performans göstergesi.",
                ]),
                .init(title: "Performans göstergesi", items: [
                    "Alt çubuğun en sağındaki sayı, Kokpit ile oturumlarının (başlattıkları komutlar dahil) o an kullandığı bellektir; beş saniyede bir yenilenir.",
                    "**Rengi** sayıya değil etkisine bakar. Gri: her şey yolunda. Sarı: Mac'in belleği daraldı ya da yazdığın harfler geç çiziliyor. Kırmızı: bellek doldu ya da yazma belirgin takılıyor.",
                    "**Tıklayınca** nedeni, yazma gecikmesi ve oturumların bellek ile işlemci kullanımı açılır. Oturuma tıklayınca ona gidersin.",
                    "Boştaki bir Claude oturumunun yanındaki ok onu yeniden başlatır: belleği boşalır, konuşma kaldığı yerden sürer. Kokpit hiçbir oturumu kendiliğinden kapatmaz.",
                ]),
                .init(title: "Kaldığın yerden açılış", items: [
                    "Uygulamayı kapatıp açtığında projelerin, sekmelerin ve açık paneller geri gelir.",
                    "Claude sekmeleri aynı konuşmayı sürdürür; terminal sekmelerinin son çıktısı salt okunur olarak geri gösterilir.",
                ]),
            ]),
        HelpTopic(
            id: "sekmeler", title: "Projeler ve sekmeler", symbol: "macwindow.on.rectangle",
            intro: "Her proje bir klasördür; içinde istediğin kadar Claude oturumu ve terminal sekmesi açabilirsin.",
            sections: [
                .init(title: "Sekme açmak ve kapatmak", items: [
                    "Sekme çubuğunda + ile Claude oturumu aç. Yanındaki ok terminal, yeni görev ve başka hesap seçeneklerini gösterir.",
                    "Sekmeye sağ tıklayınca: **Yeniden adlandır…**, **Yan panele al**, **Başka hesapla devam et**, **Sekmeyi kapat**.",
                    "Sekmenin adını Claude'un konuşmaya verdiği başlık belirler. **Yeniden adlandır…** ile verdiğin ad kalıcıdır: yeni iletiler, hesap değişikliği ve yeniden başlatma onu değiştirmez. Adı boş kaydedersen sekme otomatik adına döner. Kenar çubuğundaki ve yan paneldeki sekmelerde de sağ tıkla açılır.",
                    "⌘W odağın bulunduğu sekmeyi kapatır: ana alandaki ya da yan paneldeki terminali, tarayıcıdaysan tarayıcı sekmesini, Dosyalar'daysan açık dosyayı. Çalışan ya da seni bekleyen sekme kapanmadan önce sorulur.",
                    "Kenar çubuğunda projenin yanındaki oka tıklayınca altındaki sekmeler gizlenir. Gizliyken projenin yanındaki simge, sekmelerinden en çok ilgi isteyenin durumunu gösterir.",
                    "Bir simgenin adını ve ne işe yaradığını görmek için imleci üzerinde beklet.",
                    "Projeyi listeden kaldırmak açık sekmelerini kapatır; klasördeki dosyalara dokunulmaz.",
                ]),
                .init(title: "Oturum durumları", items: [
                    "**Çalışıyor:** Claude bir tur üzerinde çalışıyor.",
                    "**Seni bekliyor:** izin ya da yanıt bekliyor. Bekleyen oturum sayısı Dock simgesinde rozet olarak görünür.",
                    "**Bitti:** tur tamamlandı, henüz bakmadın.",
                ]),
                .init(title: "Yan panel", items: [
                    "**+** yeni sekme ekler: Değişiklikler, Dosyalar, Tarayıcı, iOS simülatörü, Android emülatörü, Tasarım ya da Terminal. Aradaki çizgiyi sürükleyince genişliği değişir.",
                    "**Genişlet** (⇧⌘↩) paneli oturumun yerine yayar; altta Claude'a yazabileceğin bir satır kalır. **Oturumu göster** eski düzene döner.",
                    "**Küçült** (⌥⌘B) paneli sağda ince bir simge şeridine indirir; simgeye tıklayınca sekme açılır.",
                    "**Yeni pencereye taşı** (⌥⌘O) sekmeyi ayrı bir pencereye alır. Pencereyi kapatınca sekme panele döner.",
                    "⌘\\ projedeki sıradaki sekmeyi yan panele alır ya da yandakini geri verir: örneğin solda Claude, sağda sunucunun terminali.",
                    "Panelin proje açılınca nasıl geleceğini Ayarlar › Yan panel'den seçersin.",
                ]),
                .init(title: "Açılış komutu", items: [
                    "Bir terminal sekmesine sağ tıklayıp **Açılış komutu ekle…** de. Sekme her başladığında komut kendiliğinden çalışır.",
                    "Örnek: `npm run dev`. Uygulamayı açtığında geliştirme sunucun da ayağa kalkar.",
                ]),
                .init(title: "Model, efor ve token göstergeleri", items: [
                    "Claude sekmesinin alt çubuğundaki **Model** ve **Efor** menüleri seçimi o oturuma komut olarak gönderir.",
                    "Giriş satırında yarım yazılmış bir istem varsa yerinde kalır: Kokpit önce Claude Code'un taslağı saklama kısayolunu (Ctrl+S) gönderir, komut çalışınca taslak geri gelir.",
                    "**Bağlam** son yanıtta modele giden token sayısını, **oturum** bu konuşmada işlenen toplamı gösterir.",
                ]),
            ]),
        HelpTopic(
            id: "hesaplar", title: "Hesaplar", symbol: "person.2",
            intro: "Birden çok Claude hesabını yan yana kullanabilirsin. Her hesabın kendi Claude Code klasörü ve girişi vardır.",
            sections: [
                .init(title: "Hesap eklemek", items: [
                    "Ayarlar › Hesaplar › **Hesap ekle**. Yeni bir klasör oluşturabilir ya da var olan bir Claude Code klasörünü seçebilirsin.",
                    "**Ayarları, skill'leri ve eklentileri ana hesapla paylaş** seçeneği başlangıçta kapalıdır. Açarsan listelenen öğeler ana hesaba bağlanır. Bu öğelerde yaptığın değişiklikler iki hesabı da etkiler.",
                    "Her hesaba bir renk verilir; sekmelerde ve kullanım kartında hesap o renkle ayırt edilir.",
                ]),
                .init(title: "Giriş yapmak", items: [
                    "Hesabın yanındaki **Giriş yap…** o hesapla bir Claude sekmesi açar; Claude Code kendi giriş ekranını gösterir.",
                    "Girişi olmayan hesap \"giriş yapılmamış\" olarak işaretlenir. Sekmede `/login` çalıştırarak da giriş yapabilirsin.",
                    "Kokpit parolanı görmez ve saklamaz; giriş Claude Code'un kendi akışıdır.",
                ]),
                .init(title: "Hesap seçmek", items: [
                    "Sekme çubuğundaki hesap seçici, o projede **yeni** sekmelerin hangi hesapla açılacağını belirler. ⌘1, ⌘2… ile de değiştirilir.",
                    "Tek bir sekmeyi başka hesapla açmak için + yanındaki oka tıklayıp **Başka hesapla**'yı seç.",
                ]),
                .init(title: "Klasöre göre hesap", items: [
                    "Ayarlar › Hesaplar'da her hesaba **Klasör kuralı** eklenebilir. Hesabı elle seçilmemiş bir proje o klasörün altındaysa o hesabı kullanır.",
                    "Birden çok kural uyarsa en derindeki klasör kazanır. Örneğin ana klasör (~) kişisel hesaba, ~/Projects/is iş hesabına bağlanırsa iş klasörleri iş hesabıyla, diğer her yer kişisel hesapla açılır.",
                    "Araç çubuğundaki hesap menüsünden yapılan seçim kuralın önüne geçer. Bir klasör yalnızca bir hesaba bağlanabilir.",
                ]),
                .init(title: "Projenin hesabını değiştirmek", items: [
                    "Araç çubuğundaki hesap menüsünden başka bir hesap seçince proje o hesaba geçer: yeni sekmeler o hesapla açılır.",
                    "O projede başka hesapla açık Claude sekmeleri de geçer: sekmedeki Claude kapatılır ve yeni hesapta yeniden başlatılır. Sekme yerinde kalır; eski hesaptaki konuşma kaydı silinmez.",
                    "Önce bir uyarı çıkar. **Konuşmayı taşı** konuşmayı öbür hesabın klasörüne kopyalar ve orada sürdürür. Claude Code taşınan konuşmayı başka hesaba ait sayar ve ilk açılışta \"This session belongs to another account\" diye onay ister; **Copy to … and continue** seçilince devam eder.",
                    "Taşınan konuşmada sekmenin adı değişmez.",
                    "**Yeni konuşma başlat** konuşmayı taşımaz: sekme yeni hesapta boş bir konuşmayla açılır, Claude Code'un hesap sorusu çıkmaz. Claude önceki konuşmayı bilmez; eski konuşma eski hesabın geçmişinde kalır ve oradan açılabilir.",
                    "**Yalnızca yeni sekmeler** açık sekmelere dokunmaz. **Bir daha sorma; hep böyle yap** işaretliyse seçimin hatırlanır ve uyarı bir daha çıkmaz.",
                    "Claude çalışıyorsa geçiş tur bitimini bekler; sekmenin üstündeki şerit bunu söyler. **Şimdi geç** turu keser ve hemen geçer (yarım kalan adım kaybolur), **Vazgeç** sekmeyi eski hesabında bırakır.",
                    "Yeniden başlatmada konuşma ve dosyalar korunur; arka planda çalışan komutlar ve alt ajanlar durur, oturuma özel izinler sıfırlanır. Yeni hesapta ilk mesaj konuşmanın tamamını yeniden okur.",
                    "Proje zaten istediğin hesaptaysa ama eski hesapla açık sekme kaldıysa, aynı menüdeki **Başka hesapla açık sekmeleri de … hesabına geçir** bunu yapar.",
                    "Ayarlar › Genel › **Hesap değiştirme**'den hem bu davranışı hem uyarıyı açıp kapatabilirsin.",
                ]),
                .init(title: "Başka hesapla devam etmek", items: [
                    "Sekmeye sağ tıklayıp **Başka hesapla devam et**'i seçince konuşma öbür hesabın klasörüne kopyalanır ve o hesapla yeni bir sekmede sürdürülür.",
                    "Eski sekme açık kalır ve o hesaptaki konuşma dosyasına dokunulmaz.",
                    "Öbür hesapta bu konuşmanın eski bir kopyası varsa güncellenir. Orada farklı ilerlemiş bir sürümü varsa önce yedeği alınır (`….jsonl.kokpit-yedek-…`) ve yeri bir uyarıda yazar; hiçbir şey silinmez.",
                    "Konuşma o hesapla zaten bir sekmede açıksa dosyalara dokunulmaz, o sekmeye gidilir.",
                    "Claude çalışırken ya da yanıt beklerken geçilmez: yarım turda kopyalanan konuşma eksik kalırdı. Tur bitince seçenek açılır.",
                    "Klasör güveni ve MCP sunucuları hesaba özeldir; öbür hesap bu klasörü ilk kez görüyorsa Claude güven sorusunu yeniden sorar.",
                ]),
            ]),
        HelpTopic(
            id: "kullanim", title: "Kullanım ve limitler", symbol: "gauge.with.dots.needle.67percent",
            intro: "Hangi hesabın limitinin ne kadar dolduğunu görür, dolmak üzereyken başka hesaba geçebilirsin.",
            sections: [
                .init(title: "Limitler kartı", items: [
                    "Kenar çubuğunun altındaki kart her hesap için 5 saatlik ve haftalık limitin doluluğunu gösterir.",
                    "Yenile düğmesi canlı sorgu açıksa yeni ölçüm ister, kapalıysa yerel kaydı tekrar okur. Her hesapta son ölçümün zamanı yazar.",
                    "Limit ölçümü alınamayan hesapta bugün bu Mac'te işlenen token sayısı gösterilir; bu bir limit yüzdesi değildir.",
                ]),
                .init(title: "Canlı limit sorgusu", items: [
                    "Kokpit her dakika Claude Code’un bu Mac’teki son kaydını okur. Canlı sorgu varsayılan olarak kapalıdır.",
                    "**Ayarlar → Hesaplar → Canlı limit sorgusu** açıkken Claude Code yaklaşık 5 dakikada bir her hesap için /usage komutuyla ölçümü yeniler. Kokpit açık sekmelere komut göndermez ve oturum anahtarı okumaz.",
                    "Her hesapla daha önce güven verdiğin bir proje Kokpit’te açık olmalı. Güncelleme başarısız olursa hesabın son ölçümü ve zamanı görünür.",
                    "Claude Code yeni bir ölçüm kaydetmediyse zaman ve yüzde değişmez. Sıfırlanmış limitler hesap önerilerinde kullanılmaz.",
                ]),
                .init(title: "Limit dolunca başka hesapla devam etmek", items: [
                    "Etkin sekmenin hesabı belirlediğin eşiği (varsayılan %90) geçince terminalin üstünde bir şerit çıkar: hangi limitin ne kadar dolduğunu, ne zaman sıfırlanacağını ve limiti en boş olan öbür hesabı gösterir.",
                    "Claude limit hatasıyla durduğunda şerit ölçümü beklemeden, birkaç saniye içinde çıkar: Kokpit konuşma kaydının sonundaki hatayı okur. Sen yeniden yazıp devam edersen ya da limit sıfırlanırsa şerit kendiliğinden kalkar.",
                    "**… ile devam et** konuşmayı o hesaba kopyalar ve yeni bir sekmede sürdürür; eski sekme açık kalır. Kokpit hesabı hiçbir zaman kendiliğinden değiştirmez.",
                    "Limit hatasıyla yarım kalan turdan sonra yeni sekmenin giriş satırına \"Kaldığın yerden devam et.\" yazılır. Göndermek sana kalır; istersen silip başka bir şey yaz.",
                    "Birden fazla uygun hesap varsa **⋯** menüsünde öbürleri doluluklarıyla listelenir. Aynı menüden ayarlara gidilir.",
                    "Bir hesap ancak şu koşullarda önerilir: girişi var, limit ölçümü var ve eşiğin altında, etkin hesapla aynı girişi paylaşmıyor ve önerilere katılıyor. Hiçbiri uymuyorsa ve limit dolduysa şerit yalnızca durumu ve sıfırlanma zamanını bildirir.",
                    "Geçince projenin yeni sekmeleri de o hesapla açılır (proje eski hesabı kullanıyorsa). Limit sıfırlanınca geri dönmek için araç çubuğundaki hesap seçiciyi kullan; Kokpit kendiliğinden geri dönmez.",
                    "× o sekmede öneriyi kapatır. Eşik uyarısını kapatman, sonradan gelen gerçek limit hatasının şeridini gizlemez.",
                ]),
                .init(title: "Limit sıfırlanınca kendiliğinden devam etmek", items: [
                    "Claude limit hatasıyla durduğunda şeritteki **Sıfırlanınca devam et** düğmesi o sekmeyi işaretler: limit yeniden açılınca sekmeye \"Kaldığın yerden devam et.\" istemi kendiliğinden gönderilir. Hesap değişmez, sekme yeniden başlamaz.",
                    "Şerit görünmüyorsa sekmeye sağ tıklayıp **Limit sıfırlanınca kendiliğinden devam et**'i işaretle; sekme bir gün limite takılırsa devam eder.",
                    "Ayarlar › Genel › **Limit sıfırlanınca otomatik devam et** bunu bütün Claude sekmeleri için açar. Varsayılan olarak kapalıdır.",
                    "Sıfırlanma anı önce limit ölçümünden, yoksa Claude'un hata iletisine yazdığı saatten okunur; istem bu andan yaklaşık bir buçuk dakika sonra gönderilir. An bilinmiyorsa şerit bunu söyler ve istem gönderilmez (5 saatlik limitte hatadan 5 saat sonrası alınır).",
                    "Gönderilen gerçek bir istemdir ve o hesabın kullanımından harcar. Aynı hata için bir kez, sekme başına en çok yarım saatte bir gönderilir.",
                    "Kokpit açık ve sekme açık olmalı; Mac uyuyorsa istem uyanınca gönderilir. Sekme başına yapılan işaret Kokpit kapanınca unutulur, ayar kalıcıdır.",
                    "Bu arada kendin bir ileti yazarsan limit hatası konuşmanın son sözü olmaktan çıkar ve istem gönderilmez.",
                ]),
                .init(title: "Hesap değiştirme ayarları", items: [
                    "Ayarlar › Genel › **Limit uyarıları** bölümünde öneriyi tümden aç ya da kapat, eşiği seç, geçişte projenin hesabının da değişip değişmeyeceğini belirle.",
                    "**Hesap değiştirme** bölümünde **Hesap değişince açık Claude sekmelerini yeniden başlat** ve **Yeniden başlatmadan önce sor** bulunur. İlki kapalıyken hesap değişikliği yalnızca yeni sekmeleri etkiler; ikincisi uyarıdaki \"bir daha sorma\" kutusunun karşılığıdır. Sorulmuyorsa **Sormadan geçerken konuşma** konuşmanın taşınacağını ya da yeni konuşma başlayacağını belirler.",
                    "Ayarlar › Hesaplar › **Hesap değiştirme önerilerine katılsın**: kapalı hesabın sekmelerinde öneri çıkmaz ve o hesap hedef olarak önerilmez. İş ve kişisel konuşmaları ayrı tutmak için kullan.",
                    "Öneri kapalıyken de sekmeye sağ tıklayıp **Başka hesapla devam et** ile elle geçebilirsin.",
                ]),
                .init(title: "Harcama dökümü", items: [
                    "Genel bakış'taki Kullanım bölümünde **Döküm**'ü seçince, bugün ya da son 7 günde hangi projenin ve hangi konuşmanın ne kadar token harcadığını görürsün.",
                    "Her satır bir projedir: toplam token, bütün harcamadaki payı ve hesap başına dağılımı. Satıra tıklayınca en çok harcayan konuşmalar adlarıyla açılır.",
                    "Ayrı çalışma kopyasında (worktree) çalışan sekmelerin harcaması projesine yazılır. Kokpit'te proje olarak ekli olmayan klasörler de kendi adlarıyla listelenir.",
                    "Alt ajanların harcaması ait oldukları konuşmaya eklenir.",
                    "Sayılar bu Mac'teki Claude Code kayıtlarından toplanan token sayılarıdır: önbellekten okunanlar sayılmaz ve plan limitinin yüzdesi değildir. Limit, modele ve önbelleğe göre farklı ağırlıklarla dolduğu için aynı token sayısı limiti aynı oranda doldurmayabilir.",
                    "Tarama büyük kayıtlarda birkaç saniye sürebilir; yenile düğmesi yeniden tarar.",
                ]),
                .init(title: "Grafikler", items: [
                    "Genel bakış'taki Kullanım bölümü son 14 günün günlük token kullanımını ve son 24 saatin 5 saatlik limit eğrisini gösterir.",
                    "Token sayıları bu Mac'teki Claude Code kayıtlarından toplanır; başka cihazlardaki kullanım görünmez.",
                    "Limit eğrisi Claude Code’un farklı zamanlarda kaydettiği yerel ölçümlerden birikir.",
                ]),
            ]),
        HelpTopic(
            id: "genel-bakis", title: "Genel bakış", symbol: "square.grid.2x2",
            intro: "Bütün projelerdeki çalışan, bekleyen ve biten oturumları tek ekranda gösterir.",
            sections: [
                .init(title: "Oturum kartları", items: [
                    "Kartlar üç grupta toplanır: seni bekleyenler, çalışanlar, bitenler. Karta tıklayınca o sekmeye gidersin.",
                    "İzin bekleyen kartta **İzin ver** ve **Reddet** düğmeleri vardır; sekmeye gitmeden yanıtlayabilirsin.",
                ]),
                .init(title: "Menü çubuğu simgesi", items: [
                    "Menü çubuğundaki Kokpit simgesi bekleyen ve çalışan oturumları ve hesap limitlerini listeler; bekleyen varsa sayısı simgenin yanında görünür.",
                    "Simgeyi Ayarlar › Genel'den kapatabilirsin.",
                ]),
                .init(title: "Bildirimler", items: [
                    "Bir oturum izin ya da yanıt beklediğinde ve turunu bitirdiğinde bildirim gönderilebilir; ikisi ayrı ayrı açılıp kapanır.",
                    "Bildirim yalnızca o sekme ekranda değilken gönderilir. Sistem izni macOS Ayarlar › Bildirimler › Kokpit altındadır.",
                ]),
            ]),
        HelpTopic(
            id: "gorevler", title: "Görevler ve çalışma kopyaları", symbol: "arrow.triangle.branch",
            intro: "Bir işi ana klasöre dokunmadan, ayrı bir çalışma kopyasında (git worktree) ve kendi dalında yaptırabilirsin.",
            sections: [
                .init(title: "Yeni görev", items: [
                    "⇧⌘T ya da + menüsünden **Yeni görev (ayrı worktree)…**. İstemi yaz; ad boşsa istemden türetilir.",
                    "Kokpit `claude/<ad>` dalını ve `<proje>-worktrees/<ad>` klasörünü oluşturur, orada bir Claude sekmesi açar ve istemi gönderir.",
                    "Aynı projede birkaç görevi aynı anda yürütebilirsin; birbirlerinin dosyalarına karışmazlar.",
                    "Proje bir git deposu olmalıdır.",
                ]),
                .init(title: "Görevi bitirmek", items: [
                    "Değişiklikler panelinde **Ana dala birleştir…** görev dalını ana dala birleştirir.",
                    "**Worktree'yi sil…** çalışma kopyasını kaldırır.",
                    "**PR aç…** dalı GitHub'a gönderip pull request açar.",
                ]),
            ]),
        HelpTopic(
            id: "degisiklikler", title: "Değişiklikler", symbol: "plus.forwardslash.minus",
            intro: "Claude'un dosyalarda ne değiştirdiğini görür, beğenmediğini geri alır, beğendiğini commit edersin. ⌘D ile açılır.",
            sections: [
                .init(title: "Farkları incelemek", items: [
                    "Panel değişen dosyaları durumu (değişti, yeni, silindi, taşındı) ve satır sayılarıyla listeler. Dosyalar tek tek gösterilir: listeden seç ya da oklarla gez.",
                    "**İncelendi, sonraki** dosyayı işaretler ve incelenmemiş sıradaki dosyaya geçer. Dosya sonradan değişirse işareti düşer. İşaretler uygulama kapanınca sıfırlanır.",
                    "Satırın içinde değişen parça ayrıca vurgulanır. Aradaki değişmeyen satırlar gizlidir; tıklayınca açılır.",
                    "**Genişlet** paneli büyütür: dosyalar solda durur, bütün farklar sağda alt alta görünür. **Yan yana** her dosyanın eski ve yeni halini iki sütunda gösterir.",
                    "Bir fark satırına sağ tıklayıp **Bu satırı Claude'a gönder**'i seçince satır etkin sekmeye yazılır; yorumunu ekleyip Return'e basarsın.",
                ]),
                .init(title: "Kapsam: neye bakıyorsun?", items: [
                    "Panel yalnızca bulunduğun dalı gösterir. Dalın adı ve gösterilen aralık listenin üstünde yazar.",
                    "**Commit edilmemiş** son commit'ten beri değişenlerdir; commit ettiklerin burada görünmez.",
                    "**Bu dalın tamamı** dalın ana daldan ayrıldığından beri değişen her şeydir: commit edilenler ve edilmeyenler birlikte. Ana daldayken yerine **Gönderilmemiş** çıkar ve uzak depoya henüz göndermediklerini gösterir.",
                    "**Tek tur** yalnızca bir istemden sonra değişenleri gösterir; tur kaydı **Ayarlar › Genel**'den açılır. Her istem gönderdiğinde Kokpit dosyaların o anki halini kaydeder.",
                    "Son 30 tur tutulur ve yalnızca uygulama açıkken; uygulamayı kapatınca tur listesi sıfırlanır.",
                ]),
                .init(title: "Bir turu geri almak", items: [
                    "Tur kapsamındayken **Bu turu geri al…** dosyaları o istemden önceki haline döndürür: değişenler eski içeriğine gelir, sonradan eklenenler silinir.",
                    "O andan beri elle yaptığın değişiklikler de geri alınır. Yanlışlıkla yaptıysan **Geri almayı geri al** eski hali getirir.",
                    "Claude çalışırken geri alma kapalıdır.",
                ]),
                .init(title: "Commit", items: [
                    "Dosyaların yanındaki kutularla hangilerinin commit'e gireceğini seç, **Commit et…** ile iletiyi yazıp commit et.",
                    "Kokpit kendiliğinden commit ya da push yapmaz.",
                ]),
                .init(title: "Pull request", items: [
                    "Ana dal dışındaki bir daldayken **PR aç…** dalı origin'e gönderir ve GitHub'da pull request açar.",
                    "Açık bir PR varsa numarası ve denetimlerin durumu (geçen, kalan, süren) panelde görünür; tıklayınca tarayıcıda açılır.",
                    "Bu özellik GitHub'ın `gh` aracını ve onda yapılmış girişi gerektirir.",
                ]),
            ]),
        HelpTopic(
            id: "telefon", title: "Telefondan erişim", symbol: "iphone",
            intro: "Kokpit'in iPhone uygulaması bu Mac'teki açık sekmeleri gösterir ve yönetir: canlı terminal, istem gönderme, izin sorularını yanıtlama, model ve efor, yeni sekme. Mac açık ve Kokpit çalışıyor olmalıdır.",
            sections: [
                .init(title: "Kurulum", items: [
                    "**Ayarlar › Telefon**'da **Telefondan erişime izin ver**'i aç. Varsayılan olarak kapalıdır. Kapalıyken telefon sunucusu çalışmaz.",
                    "Mac’te Tailscale ve komut satırı aracı gerekir. Kokpit telefon bağlantılarını yalnızca doğruladığı Tailscale adresinde TLS ile kabul eder. Mac ve iPhone uygulamalarını birlikte güncelle.",
                    "Telefon Tailscale ağına iki yoldan katılır: Tailscale uygulamasıyla ya da Kokpit'in içinden. İkincisi için telefondaki Kokpit'te **⋯ › Tailscale…** ekranında **Tailscale'i Kokpit'in içinde çalıştır**'ı aç ve bir kez giriş yap; ondan sonra Tailscale uygulamasının açık olması gerekmez. Telefon ağda **kokpit-iphone** adıyla ayrı bir cihaz olarak görünür.",
                    "Mac’te **Eşleştirme kodunu göster** düğmesine bas. Telefonda **Kodu tara** ile kodu okut. Kod 60 saniye sonra gizlenir.",
                    "Kod bir paroladır. Erişimi kapatmak kodu korur. Kod başkasına geçtiyse **Eşleştirmeyi sıfırla** ile eski kodu iptal et ve bağlı telefonların erişimini kes.",
                ]),
                .init(title: "Kodsuz eşleştirme", items: [
                    "**Ayarlar › Telefon › Telefon kodsuz eşleştirme isteyebilsin** açıkken telefon bu Mac'i **Ağdaki Mac’ler** listesinde görür ve dokununca eşleşmek ister. Varsayılan olarak kapalıdır.",
                    "Her istek Mac'te sorulur: pencerede isteyen cihazın Tailscale'deki adı yazar. **İzin Ver** dersen telefon eşleşir; isteği sen göndermediysen **Reddet**. Yazarken yanlışlıkla onaylanmasın diye izin yalnızca düğmeye tıklanarak verilir; Esc reddeder. Aynı anda tek istek beklenir ve onaylanmayan telefon bir dakika yeniden isteyemez.",
                    "Telefon listeyi üç yerden doldurur: aynı Wi-Fi'deki Mac'ler, Kokpit'in içindeki Tailscale açıksa ağdaki bütün Mac'ler ve eşleşmiş bir Mac'in bildirdiği diğer Mac'ler.",
                ]),
                .init(title: "Birden çok Mac", items: [
                    "Telefon birden çok Mac'le eşleşebilir. Üstteki Mac adına dokununca Mac'ler listelenir; oradan geçiş yapılır ya da **Mac ekle…** ile yenisi eklenir. Hepsi aynı anda bağlı kalır.",
                ]),
                .init(title: "Görsel paylaşmak", items: [
                    "Telefonda bir ekran görüntüsünü ya da fotoğrafı **Paylaş › Kokpit** ile bir Mac'teki sekmeye gönder. Görsel Mac'e kaydedilir ve yolu sekmenin istem satırına yazılır; istem gönderilmez, sekme Mac'te öne gelir.",
                    "Açık Claude sekmeleri paylaşım menüsünün üst satırında öneri olarak da çıkar; birini seçince görsel sormadan o sekmeye gider. iOS bu satırı kullanıma göre sıralar.",
                    "Mac'e o an ulaşılamazsa görsel telefonda sıraya alınır ve Kokpit uygulaması açılıp Mac'e bağlanınca gönderilir. O sırada sekme kapanmışsa görsel silinmez; sekme listesinin başında başka bir sekme seçersin.",
                ]),
                .init(title: "Telefonda", items: [
                    "Açılışta projeler, sekmeler, durumları ve limitler listelenir. İzin bekleyen sekmede **İzin ver** ve **Reddet** düğmeleri çıkar.",
                    "Sekmeye girince Mac'teki terminalin aynısı görünür. Alttaki tuş satırı (Esc, Tab, oklar, PgUp, PgDn, Enter, Ctrl+C) ve yazı kutusu sekmeye yazar; oklar ve sayfa tuşları basılı tutunca yinelenir.",
                    "Terminalde parmağınla sürükleyince geçmiş kaydırılır; köşedeki düğme en alta döndürür. Geçmiş, telefonun Mac'ten aldığı son çıktı kadardır. Ekranı kendi çizen programlarda (sayfalayıcı, düzenleyici) sürükleme Mac'e kaydırma olarak gider.",
                    "Claude sekmeleri **Konuşma** görünümünde açılır: istemler ve yanıtlar yerel metin olarak gelir, kaydırma telefonda kalır ve Mac'teki terminal daralmaz. Yanıtlar kayda yazıldıkça belirir. İzin dışındaki seçim ekranları için üstten **Terminal**'e geç.",
                    "**⋯ › Çıktıyı metin olarak aç** (terminal görünümünde) çıktıyı düz metin olarak gösterir: metin seçilip kopyalanabilir, yazı boyutu ayarlanabilir. Açıldığı andaki çıktıdır, canlı değildir.",
                    "Telefon bir sekmeyi izlerken Mac'teki terminal telefonun genişliğine daralır ki satırlar telefonda okunabilsin; sekmenin altında bunu söyleyen bir not çıkar. Telefon sekmeden çıkınca ya da bağlantı kopunca terminal eski boyutuna döner. Telefondaki **⋯** menüsünden kapatılabilir.",
                    "Erişim açıldığında zaten açık olan sekmelerin önceki çıktısı telefonda görünmez; yeni gelen çıktı görünür.",
                    "Kokpit'in içindeki Tailscale yalnızca uygulama açıkken çalışır. Uygulamaya döndüğünde bağlantı kendiliğinden yeniden kurulur; bu birkaç saniye sürebilir.",
                ]),
            ]),
        HelpTopic(
            id: "gecmis", title: "Git geçmişi", symbol: "arrow.triangle.pull",
            intro: "Projenin dallarını, commit grafiğini ve her commit'te neyin değiştiğini gösterir; dal değiştirme, fetch, pull, push, merge, rebase, cherry-pick, revert, commit ve dal silme, stash, etiket, çalışma kopyaları ve çakışma çözme de buradan yapılır. ⌘Y ile pencerenin altında açılır; yalnızca git deposu olan klasörlerde çalışır.",
            sections: [
                .init(title: "Birkaç deponun durduğu klasör", items: [
                    "Proje klasörü kendisi git deposu değilse ama altında depolar varsa (en çok üç kat aşağıda), Git paneli hepsini birlikte gösterir. Bağımlılık ve derleme klasörleriyle `git worktree` kopyaları atlanır.",
                    "**Bütün depolar** görünümünde commit'ler tarihe göre tek listede birleşir; her satırın solundaki renkli şerit ve depo adı hangi depoya ait olduğunu söyler.",
                    "Soldaki dal listesinde aynı adlı dallar tek satırdır. Dal bütün depolarda yoksa yanında bulunduğu depolar yazar. Dolu yıldız: dalı taşıyan bütün depolar onun üzerinde; yarım yıldız: yalnızca bazıları.",
                    "Bir dala tıklayınca yalnızca o dalı taşıyan depoların geçmişi listelenir.",
                    "Dala sağ tık → **N depoda bu dala geç…** dalı taşıyan her depoda dala geçer. Zorlama yoktur: kaydedilmemiş değişikliği ezilecek depoda git reddeder, o depo olduğu gibi kalır ve hangisi olduğu bildirilir.",
                    "**Tümünü getir** bütün depolarda fetch çalıştırır. Pull, push, merge, rebase, stash ve etiket işlemleri için üstteki **Depo** menüsünden tek bir depo seç; o deponun bütün Git paneli açılır.",
                    "Değişiklikler panelinde de aynı **Depo** menüsü çıkar; değişikliği olan depoların yanında dosya sayısı yazar.",
                ]),
                .init(title: "Dallar ve etiketler", items: [
                    "Soldaki liste yerel dalları, uzak dalları ve etiketleri gösterir. Yıldızlı dal üzerinde çalıştığın daldır; yanındaki ↑ ve ↓ sayıları uzak dala göre kaç commit ileride ve geride olduğunu söyler.",
                    "Adında `/` olan dallar klasörlere ayrılır: `feature/giris` dalı `feature` klasöründe `giris` olarak görünür. Uzak dallar önce uzak deponun (`origin`) klasöründe toplanır. Klasörler ve Yerel, Uzak, Etiketler başlıkları açılıp kapanır; hangilerinin açık olduğu depo başına hatırlanır.",
                    "Listenin üstündeki **Dal ara** kutusu dal ve etiket adlarında arar; arama sırasında eşleşenlerin klasörleri açık gösterilir.",
                    "Bir dala tıklayınca yalnızca onun geçmişi listelenir. **HEAD (geçerli dal)** üzerinde olduğun dalı, **Bütün dallar** hepsini birlikte gösterir.",
                    "Etkin sekme ayrı bir çalışma kopyasındaysa panel o kopyanın dalını gösterir.",
                ]),
                .init(title: "Dal değiştirmek", items: [
                    "Bir dala sağ tıklayıp **Bu dala geç**'i seç, ya da dalı seçip listenin üstündeki **Bu dala geç** düğmesine bas.",
                    "Uzak bir dalda **Yerel dal olarak al ve geç** aynı adlı yerel dalı oluşturur ve uzak dalı izlemesini sağlar; yerel dal zaten varsa ona geçilir.",
                    "Kaydedilmemiş değişikliklerin yeni dalda ezilecekse git geçişi reddeder ve hiçbir şey değişmez; nedeni listenin üstünde yazar. Zorlama yoktur.",
                    "Alt çubukta üzerinde olduğun dal yazar; etkin sekme ayrı bir çalışma kopyasındaysa o kopyanın dalı görünür. Tıklayınca yerel dallar listelenir ve seçtiğine geçilir; Git alanı kapalıyken de çalışır.",
                    "Claude çalışırken dal değiştirilemez. Etiketlere geçilmez.",
                ]),
                .init(title: "Commit etmek", items: [
                    "Listenin ilk satırı commit edilmemiş dosyalardır. Seçince sağda dosyalar ve ileti alanı görünür; işaretini kaldırdığın dosya commit'e girmez.",
                    "**Commit et ve gönder** commit'ten sonra dalı uzak depoya da gönderir ve önce onay ister.",
                    "Dosyaya tıklayınca farkı yan panelde açılır. İçi boş noktalı commit'ler henüz gönderilmemiştir.",
                ]),
                .init(title: "Fetch, pull ve push", items: [
                    "**Fetch** uzak depodaki yenilikleri indirir; dosyalarına ve dallarına dokunmaz. Dalların yanındaki ↑ ve ↓ sayıları güncellenir.",
                    "**Çek** üzerinde olduğun dalı uzak dalıyla git ayarındaki yöntemle günceller. Yöntemi kendin seçmek için aramanın yanındaki ⋯ menüsünden **Merge ile çek** ya da **Rebase ile çek**'i kullan. Fetch de aynı menüdedir.",
                    "**Gönder** üzerinde olduğun dalı uzak depoya gönderir ve önce onay ister. Dal uzakta yoksa oluşturulur. Zorlama (force push) yoktur: uzak dal ilerideyse gönderme reddedilir, önce çekersin.",
                    "Pull çakışma çıkarırsa Kokpit bunu bildirir ama çözmez; çakışmayı terminalde ya da Claude'la çözersin.",
                    "Kokpit git'i senin kurulu ayarlarınla çalıştırır. Parola ya da SSH parolası soran bir depoda işlem hata verir; o durumda terminalden yap. Uzak depo iki dakika yanıt vermezse işlem durdurulur.",
                    "Claude çalışırken bu düğmeler kapalıdır.",
                ]),
                .init(title: "Cherry-pick ve commit silme", items: [
                    "Bir commit'e sağ tıklayıp **Cherry-pick: bu dala uygula**'yı seçince o commit'in değişiklikleri üzerinde olduğun dala yeni bir commit olarak eklenir. Başka bir dalın geçmişine bakarken kullanılır.",
                    "**Commit'i sil…** commit'i ve getirdiği değişiklikleri üzerinde olduğun dalın geçmişinden çıkarır; önce onay ister. Sonraki commit'ler yeniden yazılır.",
                    "Silme yalnızca şu durumda yapılır: commit üzerinde olduğun dalda, henüz uzak depoya gönderilmemiş, birleştirme ya da ilk commit değil, ardından birleştirme gelmiyor ve kaydedilmemiş değişikliğin yok. Aksi halde nedeni yazılır ve hiçbir şey değişmez.",
                    "Cherry-pick çakışırsa çakışma bölümü açılır; commit silme çakışırsa kendiliğinden geri alınır.",
                    "Silinen commit hemen yok olmaz: sonuç iletisinde eski duruma dönmek için gereken `git reset --hard` komutu yazar.",
                ]),
                .init(title: "Revert ve dal silme", items: [
                    "Bir commit'e sağ tıklayıp **Revert: geri alan commit oluştur**'u seçince o commit'in değişikliklerini tersine çeviren yeni bir commit eklenir. Geçmiş yeniden yazılmadığı için gönderilmiş commit'lerde de güvenlidir. Çakışma çıkarsa çakışma bölümü açılır.",
                    "Yerel bir dala sağ tıklayıp **Dalı sil…** ile dalı silebilirsin; önce onay ister. Üzerinde olduğun dal silinmez.",
                    "Dalda başka hiçbir yerde olmayan commit'ler varsa onay penceresi kaç tane olduğunu söyler. Sonuç iletisinde dalı geri getirmek için gereken `git branch` komutu yazar.",
                    "Yerel dalı silmek uzak depodaki dala dokunmaz. Uzak dalı silmek için uzak dala sağ tıklayıp **Uzak depodan sil…**'i seç.",
                    "Uzak dal silme depoyu kullanan herkesi etkiler ve her zaman onay ister. Uzak deponun varsayılan dalı ile main ve master buradan silinmez. Dal uzakta zaten silinmişse yalnızca listeden kaldırılır.",
                ]),
                .init(title: "Merge ve rebase", items: [
                    "Bir dala sağ tıklayınca iki komut çıkar; ikisi de adları açıkça yazar, hangi dalın hangisine gittiği belli olsun diye.",
                    "**`<dal>` → `<senin dalın>`: birleştir (merge)** o daldaki commit'leri üzerinde olduğun dala getirir. Dalın geride kaldıysa ileri sarılır, ayrıştıysa bir birleştirme commit'i oluşur. Etiketler de birleştirilebilir.",
                    "**`<senin dalın>` dalını `<dal>` üzerine taşı (rebase)…** kendi commit'lerini o dalın ucuna yeniden yazar ve geçmişi düz tutar; önce onay ister.",
                    "Rebase commit'lerin hash'lerini değiştirdiği için yalnızca henüz gönderilmemiş commit'lerde yapılır. Taşınacak commit'lerden biri uzak depodaysa, aralarında birleştirme commit'i varsa ya da kaydedilmemiş değişikliğin varsa nedeni yazılır ve hiçbir şey değişmez; o durumda merge kullan.",
                    "İkisi de çakışırsa çakışma bölümü açılır: çözüp **Devam et**'e basarsın ya da vazgeçersin.",
                    "Sonuç iletisinde işlemi geri almak için gereken `git reset --hard` komutu yazar.",
                ]),
                .init(title: "Stash", items: [
                    "Dal arama kutusunun yanındaki **+** menüsünden **Değişiklikleri stash'le…** kaydedilmemiş değişiklikleri bir kenara alır ve çalışma kopyasını temizler. İstersen bir ileti yazarsın. Git'in izlemediği yeni dosyalar yalnızca **Yeni dosyalarla birlikte stash'le** ile alınır.",
                    "Stash'ler soldaki listede **Stash'ler** başlığı altında, iletisi ve tarihiyle görünür. Birine tıklayınca içeriği commit listesinde ve ayrıntıda açılır.",
                    "Sağ tık: **Uygula ve listeden kaldır (pop)** ya da **Uygula, listede kalsın (apply)**.",
                    "Uygularken çakışma çıkarsa çakışma bölümü açılır ve stash listede kalır; çözdükten sonra stash'i kendin silersin. **Vazgeç…** çalışma kopyasını uygulamadan önceki haline döndürür.",
                    "**Stash'i sil…** onay ister; sonuç iletisinde geri getirmek için gereken `git stash store` komutu yazar.",
                ]),
                .init(title: "Etiketler", items: [
                    "Bir commit'e sağ tıklayıp **Bu commit'e etiket ekle…** ya da **+** menüsünden **HEAD'e etiket ekle…** ile etiket oluşturursun. Açıklama yazarsan açıklamalı (annotated) etiket olur.",
                    "Etiket yalnızca bu Mac'te oluşur; Push etiketleri göndermez. Uzak depoya gitmesi için etikete sağ tıklayıp **Etiketi uzak depoya gönder…**'i seç; onay ister.",
                    "**Etiketi sil…** yalnızca yerel etiketi siler; uzak depodakine dokunmaz ve gösterdiği commit silinmez.",
                ]),
                .init(title: "Çalışma kopyaları (worktree)", items: [
                    "Depoda birden fazla çalışma kopyası varsa dal listesinin üstünde renkli bir şerit, panelin şu an hangisine baktığını söyler: **Ana klasör** ya da **Çalışma kopyası** ve klasörün adı. Panel etkin sekmenin klasörünü izler; başka kopyada çalışan bir sekmeye geçince şerit de değişir.",
                    "**Çalışma kopyaları** başlığı bütün kopyaları listeler. Her kopyanın kendi rengi vardır; ana klasör ev simgesiyle, öbürleri üst üste kare simgesiyle gösterilir. Altında üzerinde olduğu dal yazar ve içinde olduğun kopya **burada** rozetini taşır.",
                    "Yerel dallar listesinde başka bir kopyada açık olan dalın yanında o kopyanın renginde küçük bir simge durur. Aynı dal iki kopyada açılamadığı için o dala geçilmez; bunun yerine sağ tıklayıp o kopyayı terminalde açarsın.",
                    "Kopyaya sağ tık: terminal ya da Claude sekmesinde aç, Finder'da göster, yolu kopyala, **Çalışma kopyasını kaldır…**. Ana klasör ve içinde olduğun kopya kaldırılamaz; kaydedilmemiş değişiklik varsa git reddeder. Dal ve commit'ler silinmez.",
                    "Bir dala sağ tıklayıp **Ayrı çalışma kopyasında aç** dersen dal, proje klasörünün yanındaki `<proje>-worktrees` klasöründe açılır ve orada bir terminal sekmesi başlar. Uzak dal için izleyen yerel dal oluşturulur.",
                    "Yeni bir dalla Claude'a iş vermek için **Yeni görev**i kullan (Görevler ve çalışma kopyaları konusu); buradaki komut var olan dallar içindir.",
                ]),
                .init(title: "Çakışma çözme", items: [
                    "Pull, merge, rebase, cherry-pick, revert ya da stash uygulaması çakışma çıkarırsa işlem yarıda kalır ve commit listesinin üstünde turuncu bir bölüm belirir: hangi işlemin yarım kaldığını ve çakışan dosyaları gösterir. Terminalden başlattığın birleştirme ve rebase'ler de burada görünür.",
                    "**Claude ile çöz** önerilen yoldur: çakışan dosyaları çözmesi için Claude'a hazır bir istem yazar. Etkin sekme Claude ise istem oraya yazılır ve Return'e sen basarsın; değilse yeni bir Claude sekmesi açılır. Claude yalnızca dosyaları çözer; işlemi tamamlama kararı sende kalır.",
                    "Elle çözmek için dosyanın sağındaki **Elle çöz** menüsünü kullan: dosyayı birleştirme editöründe satır satır çözebilir, kendi editöründe ilk çakışma satırında açabilir, düzenledikten sonra çözüldü olarak işaretleyebilir ya da bir tarafın halini bütünüyle alabilirsin.",
                    "Çakışma işaretleri (`<<<<<<<`) duran bir dosya çözüldü olarak işaretlenmez.",
                    "Bütün dosyalar çözülünce **Devam et** işlemi tamamlar. Rebase'de sıradaki commit yeni çakışma çıkarabilir; bölüm o zaman yeniden dolar.",
                    "**Vazgeç…** işlemi iptal eder ve depoyu işlem başlamadan önceki haline döndürür; önce onay ister.",
                    "Commit silme çakışırsa yarıda bırakılmaz, kendiliğinden geri alınır. İşlem yarımken Fetch, Pull ve Push kapalıdır.",
                ]),
                .init(title: "Birleştirme editörü", items: [
                    "**Elle çöz › Birleştirme editöründe çöz…** dosyadaki her çakışmayı ayrı bir blok olarak gösterir: üstte bu dalın satırları, altta gelen satırlar. Çakışmayan metin bağlam olarak soluk görünür.",
                    "Kalmasını istediğin satırları tek tek işaretle. Sonuçta önce bu dalın seçili satırları, sonra gelen tarafın seçili satırları yer alır.",
                    "Her bloğun başındaki **Bu dal**, **Gelen**, **İkisi de** ve **Hiçbiri** düğmeleri bütün bloğu tek tıkla seçer. Rebase'de taraflar ters olduğu için adlar **Üzerine taşınan dal** ve **Kendi commit'in** olur.",
                    "Her blok için bir karar gerekir; sağ üstteki sayaç kaçının karara bağlandığını gösterir. Hepsi tamamlanınca **Kaydet ve çözüldü işaretle** dosyayı yazar ve çözüldü olarak işaretler. **Vazgeç** dosyaya dokunmaz.",
                    "Bir satırı yerinde düzenlemek için sağındaki kalem simgesine bas; Return ya da onay simgesi düzenlemeyi bitirir. Düzenlenen satır kendiliğinden seçilir ve turuncu kalemle işaretlenir; yanındaki geri ok onu özgün haline döndürür.",
                    "**Sonucu düzenle** bloğun yerine geçecek metni serbestçe yazdırır: satır ekleyebilir, silebilir, iki tarafı harmanlayabilirsin. Metin o anki seçiminle başlar. **Seçime dön** yazdığını bırakır ve satır seçimine döner.",
                    "İkili dosyalar editörde açılmaz; onlar için bir tarafın halini bütünüyle al.",
                ]),
                .init(title: "Commit listesi", items: [
                    "Her satırda grafik, ileti, o commit'i gösteren dal ve etiketler, yazar ve tarih vardır. Birleştirme commit'leri soluk yazılır.",
                    "Arama kutusu iletide, yazarda ve hash'in başında arar; arama sırasında grafik gizlenir.",
                    "Liste son 300 commit'le açılır; en altta **Daha eski commit'leri yükle** vardır. Ok tuşlarıyla satırlar arasında gezebilirsin.",
                    "Satıra sağ tıklayınca hash'i kopyalayabilir, commit'i etkin Claude sekmesine yazabilir, cherry-pick ya da revert yapabilir ya da commit'i silebilirsin.",
                ]),
                .init(title: "Commit ayrıntısı", items: [
                    "Bir commit seçince sağda iletinin tamamı, hash, yazar, tarih ve değişen dosyalar eklenen ve silinen satır sayılarıyla görünür.",
                    "Dosyaya tıklayınca o commit'teki farkı açılır. Birleştirme commit'lerinde fark ilk ebeveyne göredir.",
                ]),
                .init(title: "Sınırlar", items: [
                    "Gönderilmiş commit'i silme ve birleştirme commit'ini geri alma yoktur. Birleştirme editörü yalnızca çakışma bloklarını düzenletir; blokların dışındaki metin için dosyayı kendi editöründe aç. Bunları terminalde ya da Claude'a yaptırarak yaparsın.",
                    "Sütunların arasındaki çizgileri sürükleyerek genişliklerini, panelin üst kenarını sürükleyerek yüksekliğini değiştirebilirsin.",
                    "Liste, Claude bir turu bitirdiğinde ve yenile düğmesine bastığında güncellenir; uzak depo yalnızca sen Fetch ya da Pull'a basınca okunur.",
                ]),
            ]),
        HelpTopic(
            id: "tasarim", title: "Tasarım", symbol: "paintpalette",
            intro: "Claude'un artifact olarak ürettiği tasarım çerçevelerini (`.dc.html` dosyaları) proje klasöründen gösterir; bir öğeyi seçip Claude'a düzenletebilir ya da metnini doğrudan değiştirebilirsin. ⇧⌘E ile yan panelde açılır.",
            sections: [
                .init(title: "Dosyalar nereden gelir", items: [
                    "Panel, projenin `design` klasöründeki `.dc.html` dosyalarını okur. O klasör yoksa `designs`, `tasarim`, `docs/design`, `project`, proje kökü ve iki düzeye kadar alt klasörlere bakar.",
                    "Klasörde `canvas.json` varsa tasarımın başlığı, çerçevelerin adları, sırası ve boyutları oradan gelir; yoksa dosyalar adına göre sıralanır.",
                    "Dosyalar proje klasöründe durduğu için git'e girer: değişiklikleri Değişiklikler panelinde görür, commit edersin.",
                    "Kokpit claude.ai'deki artifact'e bağlanmaz. Artifact'teki tasarımı buraya almak ya da buradaki dosyaları artifact'e geri yayımlamak, artifact'i yöneten Claude oturumundan yapılır.",
                ]),
                .init(title: "Görüntüleme", items: [
                    "Açılışta bütün çerçeveler küçük resim olarak görünür. Birine tıklayınca çerçeve panelin genişliğine sığacak şekilde büyür; düzen her zaman çerçevenin kendi tasarım genişliğinde hesaplanır.",
                    "Dosya değişince (Claude düzenlediğinde ya da editörde kaydettiğinde) çerçeve birkaç saniye içinde kendiliğinden yenilenir.",
                    "Üstteki düğmeler dosyayı editörde açar ve klasörü Finder'da gösterir.",
                ]),
                .init(title: "Claude'a düzenletmek", items: [
                    "Büyütülmüş çerçevede fareyi öğelerin üzerinde gezdirince öğe kesikli çizgiyle çerçevelenir; tıklayınca seçilir.",
                    "Alttaki kutuya ne değişeceğini yazıp **Claude'a düzenlet**'e bas. İstem dosyanın yolunu, çerçevenin adını ve seçili öğenin işaretlemesini içerir; öğe seçmezsen çerçevenin bütünü için yazılır.",
                    "Etkin sekme Claude ise istem oraya yazılır ve Return'e sen basarsın; değilse yeni bir Claude sekmesi istemle açılır.",
                ]),
                .init(title: "Metni doğrudan değiştirmek", items: [
                    "Seçtiğin öğe yalnızca düz metin içeriyorsa (düğme yazısı, başlık, etiket) altında bir metin kutusu belirir. Yeni metni yazıp **Metni kaydet**'e basınca dosyada yalnızca o metin değişir.",
                    "Aynı metin dosyada birden fazla yerde geçiyorsa doğru olan değiştirilir. Metin dosyada sayfadakinden farklı yazılmışsa hangi yerin kastedildiği kesin olmadığı için değişiklik yapılmaz; o zaman Claude'a düzenlet ya da dosyayı editörde aç.",
                ]),
                .init(title: "Sınırlar", items: [
                    "Öğeleri sürükleyerek taşıma, boyutlandırma ve stil paneli yoktur; bunlar Claude'a ya da editöre kalır.",
                    "Şablon kullanan (`{{...}}` içeren) çerçeveler artifact'in kendi çalışma zamanına ihtiyaç duyar ve burada ham metinle görünür.",
                ]),
            ]),
        HelpTopic(
            id: "cihazlar", title: "iOS ve Android", symbol: "iphone",
            intro: "iOS simülatörünü ve Android emülatörünü yan panelde açar, uygulamanı orada dener, Claude'a da gösterirsin. ⇧⌘I ve ⇧⌘A ile açılır.",
            sections: [
                .init(title: "Cihazı kullanmak", items: [
                    "Üstteki cihaz adından başka bir cihaz seçer, açar ya da kapatırsın. Kokpit'in açtığı cihazlar Kokpit kapanınca kapanır.",
                    "Fareyle dokunur ve sürüklersin; ekrana tıkladıktan sonra klavyeyle yazarsın.",
                    "Sağdaki düğmeler ana ekrana döner, cihazı çevirir, koyu görünüme geçer ve ekran görüntüsünü panoya kopyalar. Android'de sağ tık geri tuşudur.",
                    "iOS için Xcode, Android için Android Studio ve en az bir sanal cihaz gerekir. Kokpit kendisi bir şey kurmaz.",
                    "Android emülatörü Android Studio'dan açıldıysa ekranı burada görünmeyebilir; kapatıp Kokpit'ten başlat.",
                ]),
                .init(title: "Çalıştır", items: [
                    "**Çalıştır** projenin kendi komutunu yan panelde bir terminalde başlatır. Komut proje dosyalarından bulunur; bulunamazsa sorulur.",
                    "Komutu Ayarlar › Yan panel'den ya da düğmeye sağ tıklayıp değiştirirsin. `{cihaz}` yerine seçili cihazın kimliği yazılır.",
                ]),
                .init(title: "Claude ile", items: [
                    "**Claude'a göster** ekran görüntüsünü Claude'un giriş satırına ekler; sorunu yazıp Return'e basarsın.",
                    "Claude cihazı kendisi de açabilir, ekrana bakabilir, dokunabilir ve yazabilir. O sırada altta ne yaptığı yazar; **Durdur** ile izni kesersin.",
                ]),
            ]),
        HelpTopic(
            id: "tarayici", title: "Tarayıcı", symbol: "globe",
            intro: "Terminalin yanında açılan bir tarayıcı: geliştirdiğin sayfayı görürsün, Claude da aynı sayfayı görüp kullanabilir. ⌘B ile açılır.",
            sections: [
                .init(title: "Gezinmek", items: [
                    "Adres çubuğuna `localhost:3000` gibi bir adres yaz. Yalnızca http ve https adresleri açılır.",
                    "Terminalde çıkan bir localhost bağlantısına ⌘ basılıyken tıklarsan bu panelde açılır.",
                    "Adres alanı sitenin adını gösterir; tıklayınca adresin tamamı düzenlenir.",
                    "**Konsol** bölümü açık sayfanın hata ve uyarılarını gösterir; başka sayfaya geçince temizlenir.",
                    "Panel sitelere bu Mac'teki Safari olarak görünür. Reklam ya da içerik engelleyici yoktur.",
                    "İndirdiğin dosyalar bu Mac'in **İndirilenler** klasörüne kaydedilir. Panelin altındaki satır ilerlemeyi gösterir; bitince **Finder'da göster** çıkar. Aynı adda dosya varsa üzerine yazılmaz, yenisinin adına sayı eklenir. Sekmeyi kapatmak indirmeyi durdurmaz, Kokpit'i kapatmak durdurur.",
                    "⋯ menüsünde adresi kopyalama, varsayılan tarayıcıda açma ve çerez içe aktarma bulunur.",
                ]),
                .init(title: "Sekmeler", items: [
                    "Her sayfa yan panelin şeridinde ayrı bir sekmedir; + menüsünden **Tarayıcı** yeni sayfa açar, × kapatır. Bir projede en çok 12 sayfa açılır.",
                    "Yeni pencerede açılmak isteyen bağlantılar ve açılır pencereler yeni sekmede açılır; kendini kapatan pencere onu açan sekmeye döner. Terminalde tıkladığın localhost bağlantısı da, seçili sekme doluysa, yeni sekmede açılır.",
                    "Her projenin kendi sekmeleri vardır ve uygulamayı kapatıp açınca geri gelir. Çerezler hesaba bağlıdır: aynı hesabı kullanan projeler oturumları paylaşır.",
                ]),
                .init(title: "Claude'un tarayıcıyı kullanması", items: [
                    "Yalnızca proje hesabıyla açılan Claude sekmeleri Kokpit’in tarayıcı araçlarını kullanabilir. Bu sekmeler adres açabilir, sayfanın metnini ve öğelerini okuyabilir, ekran görüntüsü alabilir, tıklayabilir, yazabilir, tuşa basabilir, kaydırabilir, menüden seçim yapabilir ve konsol kayıtlarını okuyabilir.",
                    "Claude görünen metinle tıklarken birden çok öğe eşleşirse hiçbirine tıklamaz, adayları listeler. Parola ve kart alanlarının değeri Claude'a gösterilmez.",
                    "Claude yalnızca proje klasöründeki, gizli olmayan dosyaları bir sayfaya yükleyebilir.",
                    "Claude, localhost sayfalarında JavaScript çalıştırabilir. Diğer siteler için Ayarlar › Tarayıcı'da izin vermen gerekir.",
                    "Örnek: \"localhost:3000'i aç, giriş formunu dene ve konsolda hata var mı bak.\"",
                    "Claude seçili sekmede çalışır; isterse bir adresi yeni sekmede açabilir.",
                    "Claude paneli kullanırken adres çubuğunda **Claude kullanıyor** yazar. El simgesi (**Kontrolü al**) Claude'un tarayıcıyı kullanmasını durdurur.",
                ]),
                .init(title: "Claude'a göndermek", items: [
                    "**Claude'a sor** menüsü sayfadan seçtiğini etkin Claude sekmesine yazar.",
                    "**Ekran görüntüsünü gönder:** sayfanın görüntüsü kaydedilir ve dosya yolu etkin sekmeye yazılır.",
                    "**Öğe seç ve gönder:** sayfada bir öğeye tıkla; seçicisi ve HTML'i etkin sekmeye yazılır. Esc ya da Vazgeç seçimi iptal eder.",
                    "**Konsol kayıtlarını gönder:** hata ve uyarılar etkin sekmeye yazılır.",
                    "Hiçbiri kendiliğinden gönderilmez; Return'e sen basarsın.",
                ]),
            ]),
        HelpTopic(
            id: "terminal", title: "Terminal", symbol: "terminal",
            intro: "Sekmelerin içindeki terminal: arama, tıklanabilir bağlantılar ve dosya yolları, saklanan çıktı.",
            sections: [
                .init(title: "Arama", items: [
                    "⌘F etkin terminalde arama çubuğunu açar; ⌘G sonraki, ⇧⌘G önceki eşleşmeye gider.",
                ]),
                .init(title: "Bağlantılar ve dosya yolları", items: [
                    "⌘ basılıyken bir web adresine tıklarsan açılır; localhost adresleri Kokpit'in tarayıcı panelinde açılır.",
                    "⌘ basılıyken bir dosya yoluna tıklarsan dosya Dosyalar panelinde, `dosya.swift:42` gibi satır numarası varsa o satırda açılır. ⌥⌘ ile tıklarsan dış editöründe açılır.",
                    "Editörü Ayarlar › Genel › **Dosya bağlantılarını aç** ile seç: sistem varsayılanı, Xcode, VS Code, Cursor ya da Zed.",
                ]),
                .init(title: "Çıktının saklanması", items: [
                    "Kayıt varsayılan olarak kapalıdır. Açarsan terminal sekmelerinin son 1500 satırı bu Mac’te saklanır ve uygulama yeniden açılınca salt okunur olarak geri gösterilir.",
                    "Kayıt düz metindir; ekrana yazdırdığın gizli bilgiler de içinde olabilir. Ayarlar › Genel'den kapatırsan saklananlar silinir.",
                ]),
                .init(title: .init("settings.appearance", defaultValue: "Görünüm"), items: [
                    "⌘+ ve ⌘− yazı boyutunu değiştirir.",
                    "Terminalin renkleri uygulamanın görünümüyle (koyu, açık, sistem) birlikte değişir. Claude Code'un kendi teması ayrıdır; sekmede `/theme` ile seçilir.",
                ]),
            ]),
        HelpTopic(
            id: "palet", title: "Komut paleti ve arama", symbol: "magnifyingglass",
            intro: "⌘K ile açılır. Yazmaya başla; ok tuşlarıyla seç, Return ile çalıştır.",
            sections: [
                .init(title: "Palette neler var?", items: [
                    "**Açık oturumlar:** bütün projelerdeki sekmeler, durumlarıyla. Seçince o sekmeye gidersin.",
                    "**Geçmiş konuşmalar:** seçili projedeki eski Claude konuşmaları. Seçince konuşma yeni bir sekmede sürdürülür.",
                    "**Komutlar:** yeni sekme, yeni görev, panelleri aç, hesap değiştir, proje ekle, ayarlar, Kokpit'i yeniden başlat.",
                    "**Kokpit'i yeniden başlat** uygulamayı kapatıp açar; yeni kurulan sürüme geçmek için de kullanılır. Sekmeler yeniden açılır, Claude konuşmaları kaldığı yerden sürer; terminallerde çalışan komutlar ise kapanır. Ayarlar › Genel › Kısayollar'dan ⇧⌘P kısayolu açılabilir.",
                    "**Kayıtlı istemler:** seçilen istem etkin sekmeye yazılır.",
                ]),
                .init(title: "Konuşmaların içinde arama", items: [
                    "En az üç harf yazınca Kokpit bütün projelerdeki eski konuşmaların içinde de arar ve eşleşen parçayı gösterir.",
                    "Sonucu seçince konuşma kendi klasöründe açılır; o klasör projelerinde yoksa eklenir.",
                    "Büyük bir arşivde arama birkaç saniye sürebilir. Türkçe harflerde büyük ve küçük harf ayrı sayılır.",
                ]),
                .init(title: "Kayıtlı istemler", items: [
                    "Sık kullandığın istemleri Ayarlar › İstemler'e ekle: örneğin \"Testleri çalıştır ve kırılanları düzelt.\"",
                    "Paletten seçilen istem yazılır ama gönderilmez; düzenleyip Return'e sen basarsın.",
                ]),
            ]),
        HelpTopic(
            id: "ayarlar", title: "Ayarlar", symbol: "gearshape",
            intro: "⌘, ile açılır. Altı bölümü vardır: Genel, Yan panel, Hesaplar, İstemler, Tarayıcı, Telefon.",
            sections: [
                .init(title: "Genel", items: [
                    "**Görünüm:** koyu, açık ya da sistemle aynı.",
                    "**Dil:** Türkçe, English ya da sistemle aynı. Yeni dil, Kokpit yeniden başlayınca geçerli olur. Sistem dili Türkçe değilse Kokpit İngilizce açılır.",
                    "**Menü çubuğunda simge göster.**",
                    "**Yazı boyutu:** terminalin yazı boyutu.",
                    "**Dosya yollarını aç:** ⌘-tıklanan dosyalar Dosyalar panelinde mi dış editörde mi açılsın. **Dış editör** kullanılacak uygulamayı seçer.",
                    "**Terminal sekmelerinin çıktısını sakla.**",
                    "**Terminali ekran kartıyla çiz:** Claude çalışırken sürekli yenilenen terminali ekran kartıyla (Metal) çizer, işlemci kullanımını azaltır. Başlangıçta kapalıdır.",
                    "**Kısayollar:** ⇧⌘P ile Kokpit'i yeniden başlatma. Başlangıçta kapalıdır.",
                    "**Bildirimler:** oturum beklediğinde ve turunu bitirdiğinde.",
                    "**Limit uyarıları**: limit dolarken başka hesapla devam etme önerisi, eşiği ve geçişte projenin hesabının değişmesi.",
                ]),
                .init(title: "Hesaplar", items: [
                    "Hesap ekle, adını ve rengini değiştir, giriş yap, listeden kaldır. Listeden kaldırmak hesabın klasörünü silmez.",
                ]),
                .init(title: "İstemler", items: [
                    "Komut paletinde çıkan kayıtlı istemleri ekle ve sil.",
                ]),
                .init(title: "Tarayıcı", items: [
                    "**Claude her sitede JavaScript çalıştırabilsin** başta kapalıdır. Açarsan Claude oturum açtığın sitelerde senin adına istek gönderebilir ve sayfanın sakladığı verileri okuyabilir.",
                    "Chrome ya da Safari'deki çerezleri dahili tarayıcıya aktar: siteleri listele, istediklerini ya da tümünü seç. Çoğu sitede yeniden giriş yapman gerekmez; şifreler aktarılmaz.",
                    "Tek seferlik bir kopyadır. Aktarılanları aynı yerden silebilirsin. Eski sürümde aktarılan sitelerin tüm çerezleri silinir.",
                    "Claude bu tarayıcıyı kullanabildiği için aktardığın sitelere senin adınla erişebilir. Banka ve e-posta gibi siteleri seçme.",
                    "Chrome için macOS, Anahtar Zinciri izni sorar. Safari için Kokpit'e Tam Disk Erişimi vermen gerekir.",
                ]),
                .init(title: "Telefon", items: [
                    "Telefondan erişimi aç ya da kapat, eşleştirme kodunu göster, kodsuz eşleştirme isteklerine izin ver.",
                ]),
            ]),
        HelpTopic(
            id: "dosyalar", title: "Dosyalar", symbol: "doc.text",
            intro: "Projenin dosyalarını yan panelde oku ve düzenle: kod renklendirilir, Markdown biçimli görünür.",
            sections: [
                .init(title: "Dosya açmak", items: [
                    "**⌘E** Dosyalar panelini açar. Ağaç, seçili oturumun klasörünü gösterir; oturum ayrı bir worktree'deyse oradaki dosyaları.",
                    "**⌘P** dosyayı adından açar. `store:42` yazınca 42. satırına gider. **⇧⌘F** bütün projede metin arar.",
                    "Terminalde bir dosya yoluna ⌘ ile tıklayınca dosya burada, satırında açılır. ⌥⌘ ile tıklamak dış editörde açar; varsayılanı Ayarlar › Genel'den değiştirirsin.",
                    "Tek tık dosyayı geçici sekmede (italik) açar ve bir sonraki tek tık onun yerini alır. Çift tıklayınca ya da düzenleyince sekme kalıcı olur.",
                ]),
                .init(title: "Düzenlemek ve kaydetmek", items: [
                    "Değişiklikler sen **⌘S** deyince yazılır. Kaydedilmemiş sekmede turuncu bir nokta durur.",
                    "Kaydetmediğin metin Mac'inde yedeklenir: Kokpit kapanırken sorulmaz, yeniden açınca kaldığın yerden sürer.",
                    "Claude açık dosyayı değiştirirse panel kendiliğinden yenilenir. Senin kaydedilmemiş değişikliğin varsa hiçbir şey ezilmez; farkı görüp hangisinin kalacağını seçersin.",
                    "Proje dışındaki dosyalar salt okunur açılır; **Düzenlemeyi aç** ile düzenlenir.",
                ]),
                .init(title: "Okumak", items: [
                    "Markdown dosyaları önizlemede açılır; üstten **Kaynak** ya da panel genişse **Yan yana** seçilir. İnternetteki görseller sen **Yükle** deyince indirilir.",
                    "**Anahat** düğmesi Markdown başlıklarını, kodda türleri ve işlevleri listeler.",
                    "Satır numaralarının yanındaki renkli çizgi son commit'ten beri değişen satırları gösterir. Tıklayınca eski hâlini görür, istersen geri döndürürsün.",
                ]),
                .init(title: "Claude ile", items: [
                    "Satır seçince çıkan **Claude'a gönder** dosya yolunu, satır numaralarını ve kodu istem satırına yazar; göndermeyi sen yaparsın.",
                    "Claude da bir dosyayı sana burada gösterebilir: \"şu işlevin olduğu yeri göster\" demen yeter.",
                ]),
            ]),
        HelpTopic(
            id: "kisayollar", title: "Klavye kısayolları", symbol: "keyboard",
            intro: "Bütün kısayollar menülerde de yazar.",
            shortcuts: [
                .init(keys: "⌘K", action: "Komut paleti"),
                .init(keys: "⌘T", action: "Yeni Claude sekmesi"),
                .init(keys: "⌥⌘T", action: "Yeni terminal sekmesi"),
                .init(keys: "⇧⌘T", action: "Yeni görev (ayrı worktree)"),
                .init(keys: "⌘O", action: "Proje ekle"),
                .init(keys: "⌘B", action: "Tarayıcı sekmesini aç ya da paneli küçült"),
                .init(keys: "⌘D", action: "Değişiklikler sekmesini aç ya da paneli küçült"),
                .init(keys: "⌘E", action: "Dosyalar sekmesini aç ya da paneli küçült"),
                .init(keys: "⌘P", action: "Dosyayı adından aç (ad:42 satırına gider)"),
                .init(keys: "⇧⌘F", action: "Projede ara"),
                .init(keys: "⌘S", action: "Açık dosyayı kaydet"),
                .init(keys: "⌘L", action: "Açık dosyada satıra git"),
                .init(keys: "⌥⌘F", action: "Açık dosyada bul ve değiştir"),
                .init(keys: "⌘/", action: "Satırları yorum yap ya da yorumdan çıkar"),
                .init(keys: "⇧⌘I", action: "iOS simülatörünü aç ya da paneli küçült"),
                .init(keys: "⇧⌘A", action: "Android emülatörünü aç ya da paneli küçült"),
                .init(keys: "⌘Y", action: "Git alanını aç ya da kapat"),
                .init(keys: "⇧⌘E", action: "Tasarım sekmesini aç ya da paneli küçült"),
                .init(keys: "⌘\\", action: "Sekmeyi yan panele al ya da geri ver"),
                .init(keys: "⌥⌘B", action: "Yan paneli küçült ya da aç"),
                .init(keys: "⇧⌘↩", action: "Yan paneli genişlet ya da oturumu göster"),
                .init(keys: "⌥⌘O", action: "Yan sekmeyi yeni pencereye taşı"),
                .init(keys: "⌘1 … ⌘9", action: "Yeni sekmelerin hesabını değiştir"),
                .init(keys: "⌘F", action: "Odaktaki terminalde ya da dosyada bul"),
                .init(keys: "⌘G", action: "Sonrakini bul"),
                .init(keys: "⇧⌘G", action: "Öncekini bul"),
                .init(keys: "⌘+", action: "Yazıyı büyüt"),
                .init(keys: "⌘−", action: "Yazıyı küçült"),
                .init(keys: "⌘,", action: "Ayarlar"),
                .init(keys: "⇧⌘P", action: "Kokpit'i yeniden başlat (Ayarlar › Genel'den açılır)"),
                .init(keys: "⌘?", action: "Bu yardım penceresi"),
                .init(keys: String(localized: "⌘-tık"), action: "Terminalde bağlantıyı ya da dosya yolunu aç"),
                .init(keys: String(localized: "⌥⌘-tık"), action: "Terminalde dosya yolunu dış editörde aç"),
            ]),
        HelpTopic(
            id: "gizlilik", title: "Veriler ve gizlilik", symbol: "lock.shield",
            intro: "Kokpit bu Mac'te çalışır; kendi sunucusu ya da hesabı yoktur ve kullanım verisi toplamaz.",
            sections: [
                .init(title: "Nerede ne saklanır", items: [
                    "Projelerin, sekmelerin, hesap listen, tercihlerin ve limit ölçümlerin: `~/Library/Application Support/Kokpit`.",
                    "Terminal çıktısı (açıksa) aynı klasörde, yalnızca senin okuyabileceğin dosyalarda.",
                    "Geç çizilen harflerin kaydı aynı klasörde, `yazma-gecikmesi.json` dosyasında: yalnızca süreler, saat ve sekmenin kimliği. Yazdığın metin ve bastığın tuşlar kaydedilmez.",
                    "Konuşmaların Kokpit'te değil, Claude Code'un kendi klasörlerinde durur; Kokpit onları okur ve hesaplar arası taşırken kopyalar.",
                ]),
                .init(title: "Ağa çıkanlar", items: [
                    "Telefondan erişim açıksa: telefonun ile bu Mac arasındaki bağlantı. Telefon bağlıyken Mac boşta uykuya geçmez.",
                    "Kodsuz eşleştirme açıksa bu Mac, adını ve Tailscale adresini bağlı olduğu yerel ağda (Bonjour) duyurur; aynı ağdaki herkes görebilir. Eşleşmek yine Mac'teki onaya bağlıdır. Ayar kapanınca duyuru da durur.",
                    "Telefondan paylaşılan görseller bu Mac'in geçici klasörüne (`kokpit-birakilan`) kaydedilir.",
                    "Canlı limit sorgusu açıksa Kokpit hesap limitlerini ağ üzerinden sorgular. Çalıştırdığın araçlar ve tarayıcıdaki sayfalar da ağa erişebilir.",
                ]),
                .init(title: "macOS izinleri", items: [
                    "Kokpit bir terminal olduğu için, içinde çalışan komutlar Masaüstü, Belgeler ya da İndirilenler'e dokununca macOS izni Kokpit adına sorar.",
                    "İzinleri macOS Ayarlar › Gizlilik ve Güvenlik › Dosyalar ve Klasörler altından değiştirebilirsin.",
                ]),
            ]),
    ]
}
