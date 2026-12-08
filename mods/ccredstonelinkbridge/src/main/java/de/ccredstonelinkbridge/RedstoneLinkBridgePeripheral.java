package de.ccredstonelinkbridge;

import dan200.computercraft.api.lua.LuaException;
import dan200.computercraft.api.lua.LuaFunction;
import dan200.computercraft.api.peripheral.IPeripheral;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import net.minecraft.world.item.ItemStack;

/**
 * Lua API (orijinaldekiler aynen calisir):
 * <pre>
 * getLinkSignal(f1, f2)            -> 0..15
 * sendLinkSignal(f1, f2, guc)      -> sinyal kalicidir (blok her tick ayakta tutar)
 * setSignals({ {f1, f2, guc}, ... }) -> hepsini TEK tick'te ayarlar; ayarlanan kanal sayisi
 *                                     (her eleman {freq1=, freq2=, strength=} da olabilir)
 * clearAll()                       -> tum kanallari siler
 * getActive()                      -> { {freq1, freq2, strength}, ... } (guc > 0 olanlar)
 * setWatchdog(saniye)              -> bu kadar sure hic cagri gelmezse tum sinyaller 0 olur (0 = kapali)
 * getWatchdog()                    -> saniye
 * </pre>
 */
public class RedstoneLinkBridgePeripheral implements IPeripheral {
    private final RedstoneLinkBridgeBlockEntity blockEntity;

    public RedstoneLinkBridgePeripheral(RedstoneLinkBridgeBlockEntity blockEntity) {
        this.blockEntity = blockEntity;
    }

    @Override
    public String getType() {
        return "redstone_link_bridge";
    }

    @LuaFunction(mainThread = true)
    public final int getLinkSignal(String frequency1, String frequency2) throws LuaException {
        blockEntity.touch();
        return blockEntity.getLinkSignal(parseFrequency(frequency1), parseFrequency(frequency2));
    }

    @LuaFunction(mainThread = true)
    public final void sendLinkSignal(String frequency1, String frequency2, int strength) throws LuaException {
        blockEntity.touch();
        blockEntity.sendLinkSignal(parseFrequency(frequency1), parseFrequency(frequency2), strength);
    }

    @LuaFunction(mainThread = true)
    public final int setSignals(Map<?, ?> table) throws LuaException {
        // Once hepsini dogrula, sonra uygula: hatali bir eleman yariya kadar uygulanmis birakmasin
        List<Object[]> parsed = new ArrayList<>();
        for (Map.Entry<?, ?> entry : table.entrySet()) {
            if (!(entry.getValue() instanceof Map<?, ?> item)) {
                throw new LuaException("setSignals: her eleman { f1, f2, guc } tablosu olmali");
            }
            Object f1 = first(item, 1.0, "freq1");
            Object f2 = first(item, 2.0, "freq2");
            Object s = first(item, 3.0, "strength");
            if (!(s instanceof Number number)) {
                throw new LuaException("setSignals: guc (3. deger / strength) sayi olmali");
            }
            parsed.add(new Object[] {
                parseFrequency(f1 == null ? "" : f1.toString()),
                parseFrequency(f2 == null ? "" : f2.toString()),
                (int) Math.round(number.doubleValue())
            });
        }
        blockEntity.touch();
        for (Object[] p : parsed) {
            blockEntity.sendLinkSignal((ItemStack) p[0], (ItemStack) p[1], (Integer) p[2]);
        }
        return parsed.size();
    }

    @LuaFunction(mainThread = true)
    public final void clearAll() {
        blockEntity.touch();
        blockEntity.clearAll();
    }

    @LuaFunction(mainThread = true)
    public final List<Map<String, Object>> getActive() {
        blockEntity.touch();
        return blockEntity.getActiveChannels();
    }

    @LuaFunction(mainThread = true)
    public final void setWatchdog(double seconds) {
        blockEntity.setWatchdog(seconds);
    }

    @LuaFunction(mainThread = true)
    public final double getWatchdog() {
        blockEntity.touch();
        return blockEntity.getWatchdog();
    }

    private static Object first(Map<?, ?> item, double index, String name) {
        Object value = item.get(index);
        return value != null ? value : item.get(name);
    }

    private static ItemStack parseFrequency(String value) throws LuaException {
        ItemStack stack = RedstoneLinkBridgeBlockEntity.fromFrequencyId(value);
        if (stack == null) throw new LuaException("Unknown item id: " + value);
        return stack;
    }

    @Override
    public boolean equals(IPeripheral other) {
        if (this == other) return true;
        return other instanceof RedstoneLinkBridgePeripheral that && blockEntity == that.blockEntity;
    }

    @Override
    public Object getTarget() {
        return blockEntity;
    }
}
