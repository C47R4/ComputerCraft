# Thruster'lı araç (CC: Redstone Link Bridge)

Aracın 4 duvarında, duvarla aynı yöne (dışarı) bakan birer thruster var. Bilgisayar
**redstone_link_bridge** ile Create Redstone Link frekanslarına sinyal (0-15) gönderir,
thruster'ların yanındaki link alıcıları bu sinyali thruster'a verir.

## Frekanslar

Her thruster'ın **üst yüzüne** (ya da duvara değmeyen herhangi bir boş yüzüne) bir
Create **Redstone Link** koyun, **alıcı (receiver)** moduna alın ve frekansı girin:

| Thruster (hangi duvar) | 1. slot | 2. slot |
|---|---|---|
| Ön duvar   | Tüy (feather) | Beyaz yün |
| Arka duvar | Tüy (feather) | Siyah yün |
| Sol duvar  | Tüy (feather) | Kırmızı yün |
| Sağ duvar  | Tüy (feather) | Mavi yün |

"Ön", aracı sürerken baktığınız yön. Sol/sağ da o yöne göre.

## Kurulum

Bridge'e değen bilgisayara (araçta ya da yerde, link menzilinde):
```
wget https://raw.githubusercontent.com/C47R4/ComputerCraft/main/arac/arac.lua arac.lua
```
Önce `arac test`: thruster'lar sırayla 2 sn çalışır (ÖN, ARKA, SOL, SAĞ). Doğru thruster'ın
çalıştığını kontrol edin.

## Sürüş

`arac` — tuşlar: **W/A/S/D** yön, **Space** dördü birden (yükselme), **1-9** güç, **X** dur, **Q** çıkış.

- İleri (W) için **arka** thruster çalışır (hava geriye üflenir, araç ileri itilir). Sol (A) için
  **sağ** thruster çalışır. Araç ters gidiyorsa `arac.lua` içinde `TERS = true` yapın.
- Thruster'lar aracın ortasına doğru ittiği için dönme yapılamaz.
- Program kapanınca (Q, Ctrl+T, hata) tüm sinyaller 0'a çekilir.

### Cep bilgisayarından

Bridge'li bilgisayara ve cep bilgisayarına kablosuz/ender modem takın. Cepte:
```
arac kumanda <bridge'li bilgisayarın ID'si>
```
(ID, `arac` ekranının üstünde yazar.) Kumanda 0.8 sn sessiz kalırsa araç durur.
