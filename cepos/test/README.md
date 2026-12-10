# Oyun dışı testler

Bu klasör cihaza kurulmaz. Testler bu konteynerde oyun olmadan şöyle yapılır.

## Kurulum (her oturumda)

```bash
npm i --prefix /tmp/ccnode fengari luaparse
export NODE_PATH=/tmp/ccnode/node_modules
pip install lupa
```

## 1. Sözdizimi

```bash
node cepos/test/syntax.js .
```

Bütün `.lua` dosyalarını luaparse ile denetler. Beklenen çıktı: `sozdizimi OK`.

## 2. Simülatör (en önemli test)

```bash
python3 cepos/test/sim_lupa.py hivemind/tools/sim.lua hivemind /tmp/hmsim 1500 > /tmp/hmsim.log 2>&1
```

- Yaklaşık 1 dakika sürer.
- `hivemind/tools/sim.lua` gerçek kontrolcü, karakol ve turtle kodunu, cepte de gerçek CepOS'u çalıştırır.
- `sim_lupa.py` simi lupa (Lua 5.4) içinde koşturur. lupa'da `io.popen` olmadığı için dizin listesini
  Python verir (`SIM_LISTDIR`). `lua5.4` kuruluysa sim doğrudan da çalışır.
- Cep dokunuşları sim.lua'daki `pseq(t, {...})` satırlarıyla yazılır. Biçimler: `"etiket"`, `"@x,y"`,
  `"drag:x,y>x,y"`, `"type:metin"`.
- Ekranlar `/tmp/hmsim/screen_pocket_*.txt` ve `.html` dosyalarına yazılır.
- Simin kendi CC taklidi vardır. Kodda yeni bir CC fonksiyonu kullanırsan sim.lua'ya da ekle; yoksa simde
  oyunda olmayan bir çökme görürsün.

**Beklenen sonuç.** Bu değerler CepOS'un ilk sürümünde ölçüldü. Kodu bilerek değiştirip sonuç değişirse
bu listeyi de güncelle.

- `POCKET TOUCH FAILED` satırı: 0.
- `TOUCH FAILED 'KAPAT'` satırı: 4. Bunlar monitör paneline ait ve eskiden beri var.
- `ores mined: 9`.
- `cep bilgisayarinin gonderdigi mesajlar: hivemind_view->broadcast=20 hivemind_view->ctl=1782 storage_data_ping->broadcast=1`.
- Hiçbir cep ekranında `ERROR` ya da Lua hatası yok.

## 3. Harness (hızlı CepOS senaryoları)

```bash
for t in cepos/test/o*.lua; do echo "== $t"; node cepos/test/run.js $t; done
```

- `prelude.lua` sahte CC ortamını kurar: 26x20 ekran, bellek içi `fs`, zamanlayıcılar, `rednet`/`gps` taklidi.
- Her `o*.lua` bir `SCRIPT` olay listesi doldurur:
  - `{"tick",n}`: n × 0.5 sn zaman ilerletir.
  - `{"mouse_click",1,x,y}`, `{"char",c}`, `{"key",keys.x}`: girdi olayları.
  - `{"dump","etiket"}`: ekranı yazdırır.
  - `{"lua",fn}`: istediğin kodu çalıştırır.
- Dosyaların başındaki `--` satırı ve `dump` etiketleri neyin denendiğini söyler.
- Çıktıda `ERROR` olmaması yetmez. Dökümleri okuyup ekranın gerçekten doğru olduğunu kontrol et.

## 4. Ekran görüntüsü (kullanıcıya göstermek için)

1. Simin `screen_pocket_*.html` dosyalarındaki `<pre>` içeriğini bir HTML ızgarasına koy.
   - Kontrol karakterlerini (`\x00-\x1f`) `•` ile değiştir.
   - Pocket çerçevesi için arka planı `#C6C08A` yap.
2. Playwright önceden kurulu: `require('playwright')`. `deviceScaleFactor: 2` ile `page.screenshot` al.
3. Görüntüyü scratchpad'e yaz ve kullanıcıya dosya olarak gönder.
