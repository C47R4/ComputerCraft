# Işınlanma / asansör kontrolcüsü

Barrel'daki minecart contraption'ları gelişmiş monitörde sabit boyutlu küçük tuşlar olarak listeler
(3 sütun; sığmazsa `<` `>` ile sayfa değişir). Tuşa sığmayan uzun isim tuşun içinde kayar. Bir düğmeye
dokununca o contraption dispenser'a konur. Dispenser onu atar, birkaç saniye sonra hopper onu
barrel'a geri getirir. Program bu sırada düğmeleri gri yapar ve dispenser boşalana kadar
yeni seçim almaz.

En son ışınlanılan yer düğmede sarı yazıyla `> Ev <` diye görünür, altta da `Son: Ev` yazar. Bu bilgi
`/teleport.cfg`'ye kaydedilir, bilgisayar yeniden açılınca da durur. Renkler kahve/gri tonlardadır
(program yalnız kendi monitörünün paletini değiştirir).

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
| `ad 2 Maden` | 2 numaraya "Maden" adını verir (kaydedilir) |
| `sil 2` | Verilen adı siler |
| `cik` | Programı kapatır |

Not: Bilgisayarda verilen isim eşyanın NBT özetine bağlanır. Mod bu özeti vermezse isim barrel'daki
slota bağlanır; contraption geri dönünce başka slota düşerse isim kayabilir. Bu yüzden örs önerilir.
Monitöre yazılan metinde Türkçe karakter olamaz (CC fontunda yok). Ö, Ü, Ç harfleri O, U, C olarak
yazılır. Ş, Ğ, ı ise CC'den zaten `?` olarak gelir; örste bu harfleri kullanma.

## Ayarlar (`/teleport.cfg`)

| Alan | Varsayılan | Ne |
|---|---|---|
| `title` | `"ISINLANMA"` | Monitör başlığı, ör. `"ASANSOR"` |
| `scale` | `0.5` | Monitör yazı boyutu (0.5 – 5) |
| `cols` | `3` | Tuş sütunu sayısı. Tuşlar soldan sağa, yukarıdan aşağı dizilir |
| `btnW` | hesaplanır | Tuş genişliği (karakter). Boşsa monitör genişliği sütunlara bölünür |
| `btnH` | `3` | Tuş yüksekliği |
| `redstone` | yok | Ör. `"back"`: contraption konunca bu yandan kısa redstone sinyali verir. Dispenser kendi kendine ateşlenmiyorsa kullan |
| `wait` | `15` | Dispenser bu kadar saniyede boşalmazsa uyarı verip yeniden seçime açılır |
