# PocketOS (CC:Tweaked Advanced Pocket Computer)

Pocket computer için basit, dokunmatik bir işletim sistemi.

- Ana ekranda yalnızca yüklü uygulamalar görünür, sayfa başına **2 x 3 = 6** uygulama.
- Birden fazla sayfa varsa en alttaki **< >** tuşlarıyla sayfa değişir (fare tekerleği ve sol/sağ ok tuşları da çalışır).
- Uygulamaya dokununca açılır; sağ üstteki kırmızı **x** her zaman uygulamayı kapatır.
- Ana ekranda Ctrl+T sistemi kapatıp kabuğa döner.

## Kurulum

```
wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/pocketos/install.lua
```

## Uygulama ekleme

Her uygulama `/pocketos/apps/<id>/` klasöründedir:

| Dosya | Açıklama |
|---|---|
| `main.lua` | Uygulamanın kendisi. Normal bir CC programı gibi yazılır (`term`, `os.pullEvent` ...). Ekranı başlık çubuğunun altındaki 26x19 alandır, fare koordinatları buna göre gelir. |
| `info.lua` | İsteğe bağlı: `return { name = "Saat", order = 1, color = colors.cyan, textColor = colors.black, icon = { "       ", " 12:00 ", "       " } }` (ikon 7x3 karakter) |

Uygulama `main.lua` sonuna gelince ya da `pos.exit()` çağırınca kapanır. Uygulamalara verilen `pos` tablosu:

- `pos.exit()` – uygulamayı kapatır
- `pos.setTitle(text)` – başlık çubuğundaki adı değiştirir
- `pos.getApps()` – yüklü uygulamaların listesi
- `pos.appDir`, `pos.appId`, `pos.version`

Yeni uygulamanın dosyalarını `install.lua` içindeki `FILES` listesine eklemeyi unutma.

## Uygulamalar

- **Saat** – oyun içi saat (büyük rakamlar), gün ve gerçek saat. Dokununca 24/12 saat değişir.
