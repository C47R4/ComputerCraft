# Hivemind: Claude için notlar

Kullanıcı belgesi `README.md`'de ve uzun; yalnızca ilgili bölümü oku.

- Kontrolcü her şeyi hesaplar. Turtle'lar (`agent.lua`) komutları uygular ve gördüklerini bildirir.
  - Ajan sürümü, kalp atışı mesajındaki `ver` alanıdır. Değiştirirsen kontrolcüdeki "eski ajan" uyarısına bak.
  - Turtle'lar `update github` ile main'den güncellenir. Ajan değişikliği main'e girene kadar turtle'lara ulaşmaz.
- Varsayılan ayarlar `lib/config.lua`'da. Kullanıcının kendi ayarları cihazdaki `/hivemind/local.lua`'da;
  güncellemeler onu ezmez.
- Büyük dosyalar: `lib/unit.lua`, `controller.lua` ve `lib/panel.lua` (her biri ~1700-2000 satır).
  Değiştirmeden önce ilgili bölümü oku. Her değişiklikten sonra simi çalıştır (`../cepos/test/README.md`):
  kazı sonuçları ve dokunuş hataları referans değerlerden sapmamalı.
- `lib/viewsrv.lua` cep içindir ve salt okunurdur. Oraya komut ekleme; cep turtle'ları yönetmez.
