# Drone: Claude için notlar

Kullanıcı belgesi `README.md`'de (ayarlar, tuşlar, sorun giderme).

- `drone.lua` uçarken `terminate` olayıyla kapanmaz. Hata `/drone.err` dosyasına yazılır ve kontrol
  devam eder. Bu davranışı bozma: drone havada kontrolsüz kalır.
- Gemideki bilgisayar dünyada değil, uzaktaki bir "plot" alanında durur; normal GPS orada yanlış konum
  verir. Konum sırası: CC: Sable, Astrocompass, sonra irtifa sensörüyle doğrulanmış GPS.
  Kullanıcı GPS'in gemide doğru çalıştığını söyledi. Geo scanner'ın dünyayı mı plot'u mu taradığı
  bilinmiyor: `geoLoop` yerde ve 2+ blok yukarıda iki taramayı karşılaştırıp `cfg.geoMode`'u
  ("dunya"/"plot") kendisi belirler. Optical Sensor Sable'dan haberdar (menzil sunucu ayarı, varsayılan 15).
- `/drone.cfg`'de uçarken öğrenilen değerler var: `hoverRPM`, `yawSign`, `dragK`, `trimP`, `trimR`.
  Varsayılanlar güncellense bile bunları koru.
- Cepten kumanda `cepos/services/drone.lua` ve `cepos/apps/drone.lua` ile yapılır; protokol oradaki
  dosyanın başında. `install.lua remote` CepOS'u kurar. Eski kumanda `remote_basit` rolüyle kurulur.
- Fizik yalnızca sahte ortamda denendi. Kontrol değişikliklerini kullanıcıya "önce alçakta deneyin"
  notuyla ver.
