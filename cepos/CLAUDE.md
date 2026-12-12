# CepOS: Claude için notlar

Kullanıcı belgesi ve servis/uygulama yazma rehberi `README.md`'de. Çekirdek API'sinin özeti `kernel.lua`'nın
başında, her servisin API'si kendi dosyasının başında. Burada yalnızca koddan kolayca çıkmayan şeyler var.

## Yapı

- Üç katman var:
  - `services/`: hep çalışır, veriyi ve bağlantıyı tutar. Erişim `OS.svc.<ad>` ile.
  - `apps/`: ekranlar. Kalıcı veriyi uygulama değil servis tutar.
  - `kernel.lua`: olay döngüsü, uygulama yığını, zamanlayıcılar, toast, üst çubuk, hata yalıtımı.
- Modüller `OS.loadRel` ile `{OS, U, UI}` ortamında yüklenir; `require` kullanılmaz.
- Yeni dosya eklemek için üç yer güncellenir:
  - `kernel.lua`: `SERVICE_LIST` veya `APP_LIST`. Servis sırası önemlidir, `net` ilk başlar.
  - `install.lua`: `FILES`.
  - `README.md`.
- Bir servis ya da uygulama çökerse sistem çökmez. Hata `/cepos/hata.log`'a ve SISTEM > KAYIT'a düşer.
  Kullanıcı hata bildirirse önce bunun içeriğini iste.

## Tuzaklar

- **Tekil uygulama yığını kısaltır.** `single = true` olan bir uygulama zaten açıksa, onun üstündekiler
  kapanır ve `reopen(args)` çağrılır. Bu yüzden "<" ile geri dönmek beklenenden az adım sürer. Simdeki
  dokunuş senaryoları buna göre yazıldı.
- Uygulamalar arası sonuç `OS.open(id, args, onResult)` ve `OS.finish(sonuç)` ile döner. Örnek:
  `harita` → `konumlar{new=pos}`, form kaydedince yeni konum hedef olur.
- `hive`: ilk gelen durum yalnızca "görülen uyarılar" kümesini doldurur. Açılışta eski uyarılar toast
  olmasın diye böyle.
- `drone`: elle kumandada `cmd` 0.15 sn'de bir yeniden gönderilir. Drone 1 sn içinde yenisini almazsa
  tuşları bırakılmış sayar. Uygulama `pause/close` olunca `stream(false)` çağrılmalı.
- `gps` ve `mapdata` hızlarını öndeki uygulamanın `gpsFast` / `mapSync` bayrağına göre ayarlar. Yeni bir
  harita türü uygulama yazarsan bu bayrakları koy.
- Cihazdaki dosya adları eski tek dosyalık uygulamayla aynıdır: `/waypoints.db`, `/remote.cfg`, `/pmap/`.
  Bunları değiştirme; kullanıcının dünyasındaki veriler bu dosyalarda.

## Açık fikirler

- Drone'u kayıtlı konuma otopilotla gönderme: `OS.svc.drone.goTo(OS.svc.waypoints.get(id))` hazır, ama
  arayüzde düğmesi yok. Kullanıcı bunu "ileride" istediğini söyledi.
- `arac` gemisi henüz CepOS uygulaması değil.
