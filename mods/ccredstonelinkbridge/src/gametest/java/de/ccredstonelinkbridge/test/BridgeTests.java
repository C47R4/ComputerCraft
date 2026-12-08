package de.ccredstonelinkbridge.test;

import com.simibubi.create.AllBlocks;
import com.simibubi.create.Create;
import com.simibubi.create.content.redstone.link.RedstoneLinkBlock;
import com.simibubi.create.content.redstone.link.RedstoneLinkBlockEntity;
import com.simibubi.create.content.redstone.link.LinkBehaviour;
import com.simibubi.create.content.redstone.link.IRedstoneLinkable;
import com.simibubi.create.foundation.blockEntity.behaviour.BlockEntityBehaviour;
import de.ccredstonelinkbridge.ModBlocks;
import de.ccredstonelinkbridge.RedstoneLinkBridgeBlockEntity;
import java.util.ArrayList;
import java.util.Set;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.state.BlockState;
import net.neoforged.fml.common.Mod;
import net.neoforged.neoforge.gametest.GameTestHolder;
import net.neoforged.neoforge.gametest.PrefixGameTestTemplate;

@Mod("bridgetest")
@GameTestHolder("bridgetest")
@PrefixGameTestTemplate(false)
public class BridgeTests {
    private static final BlockPos BRIDGE = new BlockPos(1, 1, 1);
    private static final BlockPos FLOOR_A = new BlockPos(4, 1, 1);
    private static final BlockPos LINK_A = new BlockPos(4, 2, 1);
    private static final BlockPos FLOOR_B = new BlockPos(6, 1, 1);
    private static final BlockPos LINK_B = new BlockPos(6, 2, 1);

    private static void receiver(GameTestHelper h, BlockPos floor, BlockPos at) {
        h.setBlock(floor, net.minecraft.world.level.block.Blocks.STONE);
        BlockState st = AllBlocks.REDSTONE_LINK.getDefaultState()
            .setValue(RedstoneLinkBlock.FACING, Direction.UP)
            .setValue(RedstoneLinkBlock.RECEIVER, true);
        h.setBlock(at, st);
        // Create link davranisini ilk veri yuklemesinde olusturur: yuklemeyi tetikle
        RedstoneLinkBlockEntity be = (RedstoneLinkBlockEntity) h.getBlockEntity(at);
        var reg = h.getLevel().registryAccess();
        be.loadWithComponents(be.saveWithFullMetadata(reg), reg);
    }

    // LinkBehaviour ilk tick'te olusur: frekansi sonra ayarla
    private static void frequency(GameTestHelper h, BlockPos at, ItemStack f1, ItemStack f2) {
        RedstoneLinkBlockEntity be = (RedstoneLinkBlockEntity) h.getBlockEntity(at);
        LinkBehaviour link = BlockEntityBehaviour.get(be, LinkBehaviour.TYPE);
        link.setFrequency(true, f1);
        link.setFrequency(false, f2);
    }

    private static int received(GameTestHelper h, BlockPos at) {
        return ((RedstoneLinkBlockEntity) h.getBlockEntity(at)).getReceivedSignal();
    }

    /** Iki farkli cift ayni anda, tek gonderimle kalici; baska bir sey bridge'i ag'dan atsa da geri gelir. */
    @GameTest(template = "empty", timeoutTicks = 200)
    public static void persistentSignals(GameTestHelper h) {
        h.setBlock(BRIDGE, ModBlocks.REDSTONE_LINK_BRIDGE.get());
        receiver(h, FLOOR_A, LINK_A);
        receiver(h, FLOOR_B, LINK_B);
        RedstoneLinkBridgeBlockEntity bridge = (RedstoneLinkBridgeBlockEntity) h.getBlockEntity(BRIDGE);

        h.runAfterDelay(1, () -> {
            frequency(h, LINK_A, new ItemStack(Items.WHITE_WOOL), new ItemStack(Items.STONE));
            frequency(h, LINK_B, new ItemStack(Items.BLACK_WOOL), new ItemStack(Items.STONE));
        });
        h.runAfterDelay(2, () -> {
            bridge.sendLinkSignal(new ItemStack(Items.WHITE_WOOL), new ItemStack(Items.STONE), 15);
            bridge.sendLinkSignal(new ItemStack(Items.BLACK_WOOL), new ItemStack(Items.STONE), 7);
        });
        // 60 tick sonra hala acik mi
        h.runAfterDelay(62, () -> {
            h.assertTrue(received(h, LINK_A) == 15, "A 60 tick sonra 15 olmali, " + received(h, LINK_A));
            h.assertTrue(received(h, LINK_B) == 7, "B 60 tick sonra 7 olmali, " + received(h, LINK_B));
            // Disaridan (baska bir modun yapabilecegi gibi) bridge kanalini ag'dan at ve ag'i guncelle
            for (Set<IRedstoneLinkable> net : Create.REDSTONE_LINK_NETWORK_HANDLER.networksIn(h.getLevel()).values()) {
                for (IRedstoneLinkable l : new ArrayList<>(net)) {
                    if (!(l instanceof LinkBehaviour)) {
                        net.remove(l);
                    }
                }
                for (IRedstoneLinkable l : new ArrayList<>(net)) {
                    Create.REDSTONE_LINK_NETWORK_HANDLER.updateNetworkOf(h.getLevel(), l);
                }
            }
        });
        h.runAfterDelay(63, () -> h.assertTrue(received(h, LINK_A) == 15,
            "Ag'dan atildiktan 1 tick sonra geri gelmeli, " + received(h, LINK_A)));
        h.runAfterDelay(80, () -> {
            bridge.sendLinkSignal(new ItemStack(Items.WHITE_WOOL), new ItemStack(Items.STONE), 0);
        });
        h.runAfterDelay(83, () -> {
            h.assertTrue(received(h, LINK_A) == 0, "0 gonderince kapanmali, " + received(h, LINK_A));
            h.assertTrue(received(h, LINK_B) == 7, "B etkilenmemeli, " + received(h, LINK_B));
            // watchdog: 1 sn cagri yoksa hepsi 0
            bridge.setWatchdog(1.0);
        });
        h.runAfterDelay(110, () -> h.assertTrue(received(h, LINK_B) == 0,
            "Watchdog 1 sn sonra kapatmali, " + received(h, LINK_B)));
        h.runAfterDelay(111, h::succeed);
    }
}
