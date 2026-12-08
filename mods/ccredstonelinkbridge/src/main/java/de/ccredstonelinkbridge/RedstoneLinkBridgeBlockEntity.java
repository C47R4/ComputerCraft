package de.ccredstonelinkbridge;

import com.simibubi.create.Create;
import com.simibubi.create.content.redstone.link.IRedstoneLinkable;
import com.simibubi.create.content.redstone.link.RedstoneLinkNetworkHandler;
import com.simibubi.create.content.redstone.link.RedstoneLinkNetworkHandler.Frequency;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import net.createmod.catnip.data.Couple;
import net.minecraft.core.BlockPos;
import net.minecraft.core.HolderLookup;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.nbt.CompoundTag;
import net.minecraft.nbt.ListTag;
import net.minecraft.nbt.Tag;
import net.minecraft.resources.ResourceLocation;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.entity.BlockEntity;
import net.minecraft.world.level.block.state.BlockState;

/**
 * Kisisel surum. Orijinalden farklari:
 * <ul>
 *   <li>Blok her tick calisir. Ag'dan dusen kanallari (Create'in isAlive kontrolu, baska bir modun
 *       ag'i yeniden hesaplamasi vb.) geri ekler ve sinyali 0'dan buyuk olan kanallarin ag'ini her tick
 *       yeniden hesaplatir. Boylece gonderilen sinyal kalici olur; Lua'dan tekrar gondermek gerekmez.</li>
 *   <li>Orijinalde "registered" bayragi kanal ag'dan Create tarafindan cikarilsa bile true kaliyordu;
 *       kanal bir daha eklenmiyordu. Artik ag'da olup olmadigi her tick dogrudan kontrol edilir.</li>
 *   <li>Watchdog: ayarlanirsa, bilgisayar o kadar sure hic cagri yapmazsa tum sinyaller 0'a cekilir.</li>
 * </ul>
 */
public class RedstoneLinkBridgeBlockEntity extends BlockEntity {
    private final Map<String, RedstoneLinkChannel> channels = new LinkedHashMap<>();

    /** 0 = kapali. Aksi halde son Lua cagrisindan bu kadar tick sonra tum sinyaller 0 olur. */
    private int watchdogTicks;
    private long lastTouch;
    private boolean watchdogTripped;

    public RedstoneLinkBridgeBlockEntity(BlockPos pos, BlockState state) {
        super(ModBlockEntities.REDSTONE_LINK_BRIDGE.get(), pos, state);
    }

    // ------------------------------------------------------------------ yasam dongusu

    @Override
    public void onLoad() {
        super.onLoad();
        Level currentLevel = level;
        if (currentLevel == null || currentLevel.isClientSide) return;
        lastTouch = currentLevel.getGameTime();
        for (RedstoneLinkChannel channel : channels.values()) {
            channel.ensureInNetwork(currentLevel);
            channel.update(currentLevel);
        }
    }

    @Override
    public void setRemoved() {
        Level currentLevel = level;
        if (currentLevel != null && !currentLevel.isClientSide) {
            for (RedstoneLinkChannel channel : channels.values()) channel.removeFromNetwork(currentLevel);
        }
        super.setRemoved();
    }

    public static void serverTick(Level level, BlockPos pos, BlockState state, RedstoneLinkBridgeBlockEntity be) {
        be.tickServer(level);
    }

    private void tickServer(Level currentLevel) {
        if (channels.isEmpty()) return;

        if (watchdogTicks > 0 && !watchdogTripped && currentLevel.getGameTime() - lastTouch > watchdogTicks) {
            watchdogTripped = true;
            for (RedstoneLinkChannel channel : channels.values()) {
                if (channel.transmittedStrength != 0) {
                    channel.transmittedStrength = 0;
                    channel.dirty = true;
                }
            }
            setChanged();
        }

        for (RedstoneLinkChannel channel : channels.values()) {
            boolean readded = channel.ensureInNetwork(currentLevel);
            if (readded || channel.dirty || channel.transmittedStrength > 0) {
                channel.dirty = false;
                channel.update(currentLevel);
            }
        }
    }

    /** Her Lua cagrisinda: watchdog sayacini sifirla. */
    void touch() {
        if (level != null) lastTouch = level.getGameTime();
        watchdogTripped = false;
    }

    public void setWatchdog(double seconds) {
        watchdogTicks = seconds <= 0 ? 0 : Math.max(1, (int) Math.round(seconds * 20));
        touch();
    }

    public double getWatchdog() {
        return watchdogTicks / 20.0;
    }

    // ------------------------------------------------------------------ Lua'dan cagrilanlar

    public int getLinkSignal(ItemStack first, ItemStack last) {
        Level currentLevel = level;
        if (currentLevel == null || currentLevel.isClientSide) return 0;
        return querySignal(currentLevel, Couple.create(Frequency.of(normalize(first)), Frequency.of(normalize(last))));
    }

    /** Kanali olusturur ya da gucunu degistirir. Degisiklik hemen ag'a yayilir. */
    public void sendLinkSignal(ItemStack first, ItemStack last, int strength) {
        ItemStack f1 = normalize(first);
        ItemStack f2 = normalize(last);
        String key = channelKey(f1, f2);
        RedstoneLinkChannel channel = channels.get(key);
        Level currentLevel = level;
        int clamped = clampStrength(strength);

        if (channel == null) {
            channel = new RedstoneLinkChannel(f1, f2, clamped);
            channels.put(key, channel);
            setChanged();
            if (currentLevel != null && !currentLevel.isClientSide) {
                channel.ensureInNetwork(currentLevel);
                channel.update(currentLevel);
            }
            return;
        }

        if (channel.transmittedStrength == clamped) return;
        channel.transmittedStrength = clamped;
        setChanged();
        if (currentLevel != null && !currentLevel.isClientSide) {
            channel.ensureInNetwork(currentLevel);
            channel.update(currentLevel);
        }
    }

    public void clearAll() {
        if (channels.isEmpty()) return;
        Level currentLevel = level;
        if (currentLevel != null && !currentLevel.isClientSide) {
            for (RedstoneLinkChannel channel : channels.values()) channel.removeFromNetwork(currentLevel);
        }
        channels.clear();
        setChanged();
    }

    public List<Map<String, Object>> getActiveChannels() {
        List<Map<String, Object>> result = new ArrayList<>();
        for (RedstoneLinkChannel channel : channels.values()) {
            if (channel.transmittedStrength <= 0) continue;
            Map<String, Object> entry = new LinkedHashMap<>();
            entry.put("freq1", frequencyToString(channel.frequencyFirst));
            entry.put("freq2", frequencyToString(channel.frequencyLast));
            entry.put("strength", channel.transmittedStrength);
            result.add(entry);
        }
        return result;
    }

    // ------------------------------------------------------------------ yardimcilar

    static int clampStrength(int strength) {
        return Math.max(0, Math.min(15, strength));
    }

    static ItemStack normalize(ItemStack stack) {
        if (stack == null || stack.isEmpty()) return ItemStack.EMPTY;
        ItemStack copy = stack.copy();
        copy.setCount(1);
        return copy;
    }

    private static int querySignal(Level currentLevel, Couple<Frequency> key) {
        int power = 0;
        Set<IRedstoneLinkable> network = handler().networksIn(currentLevel).get(key);
        if (network == null) return 0;
        for (IRedstoneLinkable linkable : network) {
            power = Math.max(power, linkable.getTransmittedStrength());
            if (power >= 15) return 15;
        }
        return power;
    }

    static String frequencyToString(ItemStack stack) {
        if (stack.isEmpty()) return "";
        return BuiltInRegistries.ITEM.getKey(stack.getItem()).toString();
    }

    private static String channelKey(ItemStack first, ItemStack last) {
        return frequencyToString(first) + "|" + frequencyToString(last);
    }

    /** "" = bos slot. Bilinmeyen esya: null. */
    public static ItemStack fromFrequencyId(String value) {
        String id = value == null ? "" : value.trim();
        if (id.isEmpty()) return ItemStack.EMPTY;
        ResourceLocation location = ResourceLocation.tryParse(id);
        if (location == null) return null;
        return BuiltInRegistries.ITEM.getOptional(location)
            .map(ItemStack::new)
            .filter(stack -> !stack.isEmpty())
            .orElse(null);
    }

    private static RedstoneLinkNetworkHandler handler() {
        return Create.REDSTONE_LINK_NETWORK_HANDLER;
    }

    // ------------------------------------------------------------------ kayit (orijinalle ayni bicim)

    @Override
    protected void saveAdditional(CompoundTag tag, HolderLookup.Provider provider) {
        super.saveAdditional(tag, provider);
        ListTag channelList = new ListTag();
        for (RedstoneLinkChannel channel : channels.values()) channelList.add(channel.save());
        tag.put("Channels", channelList);
        tag.putInt("WatchdogTicks", watchdogTicks);
    }

    @Override
    protected void loadAdditional(CompoundTag tag, HolderLookup.Provider provider) {
        super.loadAdditional(tag, provider);
        channels.clear();
        watchdogTicks = tag.getInt("WatchdogTicks");
        if (tag.contains("Channels", Tag.TAG_LIST)) {
            for (Tag entry : tag.getList("Channels", Tag.TAG_COMPOUND)) {
                if (entry instanceof CompoundTag channelTag) {
                    RedstoneLinkChannel channel = loadChannel(channelTag);
                    if (channel != null) channels.put(channel.key(), channel);
                }
            }
        } else if (tag.contains("FrequencyFirst") || tag.contains("FrequencyLast")) {
            RedstoneLinkChannel channel = loadChannel(tag);
            if (channel != null) channels.put(channel.key(), channel);
        }
    }

    private RedstoneLinkChannel loadChannel(CompoundTag tag) {
        ItemStack first = fromFrequencyId(tag.getString("FrequencyFirst"));
        ItemStack last = fromFrequencyId(tag.getString("FrequencyLast"));
        if (first == null || last == null) return null;
        return new RedstoneLinkChannel(first, last, tag.getInt("Transmit"));
    }

    // ------------------------------------------------------------------ kanal

    private final class RedstoneLinkChannel implements IRedstoneLinkable {
        private final ItemStack frequencyFirst;
        private final ItemStack frequencyLast;
        private final Couple<Frequency> networkKey;
        private int transmittedStrength;
        private boolean dirty = true;

        private RedstoneLinkChannel(ItemStack frequencyFirst, ItemStack frequencyLast, int transmittedStrength) {
            this.frequencyFirst = normalize(frequencyFirst);
            this.frequencyLast = normalize(frequencyLast);
            this.networkKey = Couple.create(Frequency.of(this.frequencyFirst), Frequency.of(this.frequencyLast));
            this.transmittedStrength = clampStrength(transmittedStrength);
        }

        private CompoundTag save() {
            CompoundTag tag = new CompoundTag();
            tag.putString("FrequencyFirst", frequencyToString(frequencyFirst));
            tag.putString("FrequencyLast", frequencyToString(frequencyLast));
            tag.putInt("Transmit", transmittedStrength);
            return tag;
        }

        private String key() {
            return channelKey(frequencyFirst, frequencyLast);
        }

        /** Ag'da degilse ekler. Eklendiyse true. */
        private boolean ensureInNetwork(Level currentLevel) {
            Set<IRedstoneLinkable> network = handler().getNetworkOf(currentLevel, this);
            if (network.contains(this)) return false;
            network.add(this);
            return true;
        }

        private void removeFromNetwork(Level currentLevel) {
            handler().removeFromNetwork(currentLevel, this);
        }

        private void update(Level currentLevel) {
            if (currentLevel != null && !currentLevel.isClientSide) {
                handler().updateNetworkOf(currentLevel, this);
            }
        }

        @Override
        public int getTransmittedStrength() {
            return transmittedStrength;
        }

        @Override
        public void setReceivedStrength(int power) {
        }

        @Override
        public boolean isListening() {
            return false;
        }

        @Override
        public boolean isAlive() {
            return level != null && !isRemoved();
        }

        @Override
        public Couple<Frequency> getNetworkKey() {
            return networkKey;
        }

        @Override
        public BlockPos getLocation() {
            return worldPosition;
        }
    }
}
