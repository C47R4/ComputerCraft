# Işınlanma / asansör kontrolcüsü

Barrel'daki minecart contraption'ları gelişmiş monitörde sabit boyutlu küçük tuşlar olarak listeler
(3 sütun; sığmazsa `<` `>` ile sayfa değişir). Tuşa sığmayan uzun isim tuşun içinde kayar. Bir düğmeye
dokununca o contraption dispenser'a konur. Dispenser onu atar, birkaç saniye sonra hopper onu
barrel'a geri getirir. Program bu sırada düğmeleri gri yapar ve dispenser boşalana kadar
yeni seçim almaz.

Barrel'da bir kez görülen her contraption hatırlanır. Barrel'dan çıkınca (ışınlanmada ya da elle
alınınca) listede gri olarak kalır. Bu liste yalnız bellektedir: bilgisayar yeniden başlayınca silinir
ve o an barrel'da olanlarla yeniden başlar.

### Sıra

Tuşa basmak (ya da cepten seçmek) yeri **sıraya** koyar. Sırada tek yer olur: başka bir tuşa basılırsa
sıradaki onunla değişir. Biri bütün tuşlara art arda bassa da makine tek seferde bir kart gönderir ve en
son basılanı aklında tutar. Sıradaki yer ancak şunlar sağlanınca gönderilir:

- şu an ışınlanma sürmüyor,
- bilinen bütün kartlar barrel'da (biri dışarıdaysa önce o dönmeli),
- dispenser boş.

Her şey hazırsa basınca hemen gider. Sıradaki tuş altın renginde görünür, altta
`Sirada: Ev (Maden donmedi)` gibi neyi beklediği yazar. Sırayı bilgisayarda `iptal` yazarak ya da cepte
`SIRAYI IPTAL ET` ile boşaltabilirsin.

Bir kartı elle barrel'dan alıp geri koymazsan sıradaki hiç gitmez; bilgisayarı yeniden başlatmak listeyi
ve sırayı temizler.

En son ışınlanılan yerin tuşu sarı yazılır, altta da `Son: Ev` yazar. Bu da yeniden başlayınca silinir.
Renkler kahve/gri tonlardadır (program yalnız kendi monitörünün paletini değiştirir).

## Kurulum

Bilgisayarda:

```
wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/teleport/install.lua teleport
```

Program `/teleport.lua` olarak kurulur ve açılışta kendiliğinden başlar.

## Bağlantı

- **Barrel** ve **dispenser**'a birer **wired modem** tak, kabloyla bilgisayardaki wired modeme bağla
  ve modemlere sağ tıklayıp aç (kırmızı olsun). Eşya aktarımı yalnız aynı kablo ağındaki envanterler
  arasında güvenilir çalışır. Bilgisayarın yanına doğrudan değmeleri yetmeyebilir.
- **Monitör** bilgisayarın yanında ya da aynı ağda olabilir.

Ağda birden çok barrel varsa, hangisinin kullanılacağını `/teleport.cfg` içindeki `barrel` alanına
adını (ör. `minecraft:barrel_0`) yazarak seç. `dispenser` ve `monitor` için de aynısı geçerli.

## İsimler

Düğmede şu sırayla isim görünür:

1. Bilgisayarda `ad` komutuyla verdiğin isim
2. Örsle (anvil) verilmiş isim
3. Hiçbiri yoksa `Kontrapsiyon 1`, `Kontrapsiyon 2`, ...

En sağlam yol contraption'ları örste isimlendirmek. Bilgisayar klavyesinden de isim verilebilir:

| Komut | Ne yapar |
|---|---|
| `liste` | Numaraları gösterir |
| `iptal` | Sıradaki seçimi iptal eder |
| `ad 2 Maden` | 2 numaraya "Maden" adını verir (kaydedilir) |
| `sil 2` | Verilen adı siler |
| `cik` | Programı kapatır |

Bilgisayarda verilen isimler `/teleport.cfg`'ye kaydedilir ve yeniden başlayınca silinmez.

Not: Contraption'lar eşyanın NBT özetiyle ayırt edilir. CC bu özeti vermezse barrel'daki slota göre
ayırt edilir; contraption geri dönünce başka slota düşerse yeni bir tuş gibi görünür, eskisi gri kalır.
Bu durumda bilgisayarı yeniden başlatmak listeyi temizler.
Monitöre yazılan metinde Türkçe karakter olamaz (CC fontunda yok). Ö, Ü, Ç harfleri O, U, C olarak
yazılır. Ş, Ğ, ı ise CC'den zaten `?` olarak gelir; örste bu harfleri kullanma.

## Uzaktan kontrol (cep bilgisayarı)

CepOS'ta **ISINLANMA** uygulaması bu protokolü kullanır: yerler tuş olarak listelenir, dokununca
ışınlanılır. CepOS'u güncellemek yeter (SISTEM > `GUNCELLE`). Aşağısı kendi programını yazmak isteyenler için.

Bilgisayara bir **kablosuz ya da ender modem** tak. Program açılınca bütün modemleri açar ve
`teleport` protokolüyle rednet mesajı dinler. Bilgisayarın ID'si açılışta ekrana yazılır.

| Gönderilen | Cevap |
|---|---|
| `{t="find"}` (broadcast olabilir) | `{t="here", name="ISINLANMA"}` |
| `{t="list"}` | `{t="list", name, busy, last, queued, waiting, items={ {i, key, name, here, ready}, ... }}` |
| `{t="go", i=2}` ya da `{t="go", name="Ev"}` ya da `{t="go", key=...}` | `{t="go", ok, queued, name, err}` |
| `{t="cancel"}` | `{t="cancel", ok=true}` |

- `go` yeri sıraya koyar (yukarıdaki "Sıra" bölümü). `ok=true, queued=false`: hemen gönderildi.
  `ok=true, queued=true`: sırada bekliyor. `ok=false`: `err="boyle bir yer yok"`.
- `here`: kart barrel'da mı. `ready`: seçilirse hemen gider mi.
- `busy`: şu an ışınlanılan yer. `last`: en son ışınlanılan yer. `queued`: sıradaki yer,
  `waiting`: neyi beklediği (ör. `Maden donmedi`).
- Son 30 saniye içinde `list` ya da `go` gönderen bilgisayarlara, durum değişince istemeden de
  yeni bir `{t="list", ...}` gönderilir. Cep uygulaması ekranını bununla tazeleyebilir.
- `name` büyük/küçük harf farkı gözetmeden eşleşir.

Cepten deneme (Lua komut satırında):

```lua
rednet.open("back")
rednet.send(<bilgisayar id>, {t="list"}, "teleport")
print(textutils.serialize(select(2, rednet.receive("teleport", 2))))
```

## Ayarlar (`/teleport.cfg`)

| Alan | Varsayılan | Ne |
|---|---|---|
| `title` | `"ISINLANMA"` | Monitör başlığı, ör. `"ASANSOR"` |
| `scale` | `0.5` | Monitör yazı boyutu (0.5 – 5) |
| `cols` | `3` | Tuş sütunu sayısı. Tuşlar soldan sağa, yukarıdan aşağı dizilir |
| `btnW` | hesaplanır | Tuş genişliği (karakter). Boşsa monitör genişliği sütunlara bölünür |
| `btnH` | `3` | Tuş yüksekliği |
| `redstone` | yok | Ör. `"back"`: contraption konunca bu yandan kısa redstone sinyali verir. Dispenser kendi kendine ateşlenmiyorsa kullan |
| `allow` | herkes | Uzaktan komut gönderebilecek bilgisayar ID'leri, ör. `{12, 15}` |
| `wait` | `15` | Dispenser bu kadar saniyede boşalmazsa uyarı verip yeniden seçime açılır |
