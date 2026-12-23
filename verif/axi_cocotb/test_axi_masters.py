import os
import random
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer
from cocotbext.axi import AxiLiteBus, AxiLiteReadBus, AxiLiteRam, AxiLiteRamRead, AxiResp


class AxiLiteProtocolMonitor:
    """Checks AXI4-Lite handshake stability rules on every clock edge."""
    def __init__(self, dut, prefix, has_write=True):
        self.dut = dut
        self.p = prefix
        self.has_write = has_write
        self.errors = 0
        self.aw_prev = None
        self.w_prev = None
        self.ar_prev = None

    def sig(self, name):
        return getattr(self.dut, f"{self.p}_{name}")

    def check_cycle(self):
        if int(self.dut.aresetn.value) == 0:
            self.aw_prev = self.w_prev = self.ar_prev = None
            return

        # AR channel: VALID and ARADDR must remain stable until ARREADY
        arvalid = int(self.sig("arvalid").value)
        arready = int(self.sig("arready").value)
        araddr = int(self.sig("araddr").value)
        if self.ar_prev is not None:
            if not arvalid or araddr != self.ar_prev:
                self.dut._log.error(f"AR stability violation: prev={self.ar_prev:#x} valid={arvalid} addr={araddr:#x}")
                self.errors += 1
        self.ar_prev = araddr if (arvalid and not arready) else None

        if self.has_write:
            awvalid = int(self.sig("awvalid").value)
            awready = int(self.sig("awready").value)
            awaddr = int(self.sig("awaddr").value)
            if self.aw_prev is not None:
                if not awvalid or awaddr != self.aw_prev:
                    self.dut._log.error(f"AW stability violation: prev={self.aw_prev:#x} valid={awvalid} addr={awaddr:#x}")
                    self.errors += 1
            self.aw_prev = awaddr if (awvalid and not awready) else None

            wvalid = int(self.sig("wvalid").value)
            wready = int(self.sig("wready").value)
            wdata = int(self.sig("wdata").value)
            wstrb = int(self.sig("wstrb").value)
            if self.w_prev is not None:
                if not wvalid or (wdata, wstrb) != self.w_prev:
                    self.dut._log.error(f"W stability violation")
                    self.errors += 1
            self.w_prev = (wdata, wstrb) if (wvalid and not wready) else None


async def run_proto_monitor(dut, mon):
    while True:
        await RisingEdge(dut.aclk)
        mon.check_cycle()


def rand_stall(rng, p=0.45):
    while True:
        yield 1 if rng.random() < p else 0


@cocotb.test()
async def test_imem_master_random(dut):
    """5,000+ random reads on axi_lite_imem_master with random AR/R back-pressure + SLVERR check."""
    cocotb.start_soon(Clock(dut.aclk, 10, units="ns").start())
    rng = random.Random(202601)

    ram = AxiLiteRamRead(AxiLiteReadBus.from_prefix(dut, "m_axi"), dut.aclk, dut.aresetn, reset_active_level=False, size=0x10000)
    # Fill RAM with known pattern
    mem_words = {}
    for off in range(0, 0x2000, 4):
        val = rng.getrandbits(32)
        mem_words[off] = val
        ram.write_dword(off, val)

    # Random back-pressure on AR and R
    ram.ar_channel.set_pause_generator(rand_stall(rng, 0.5))
    ram.r_channel.set_pause_generator(rand_stall(rng, 0.5))

    mon = AxiLiteProtocolMonitor(dut, "m_axi", has_write=False)
    cocotb.start_soon(run_proto_monitor(dut, mon))

    dut.aresetn.value = 0
    dut.imem_valid.value = 0
    dut.imem_addr.value = 0
    for _ in range(5):
        await RisingEdge(dut.aclk)
    dut.aresetn.value = 1
    await RisingEdge(dut.aclk)

    # 5,500 random reads
    n_tx = int(os.environ.get("IMEM_TX", "5500"))
    for i in range(n_tx):
        off = rng.randrange(0, 0x2000, 4)
        dut.imem_addr.value = off
        dut.imem_valid.value = 1
        while True:
            await RisingEdge(dut.aclk)
            if int(dut.imem_ready.value) == 1:
                got = int(dut.imem_rdata.value)
                exp = mem_words[off]
                assert got == exp, f"IMEM mismatch tx={i} addr={off:#x} got={got:#010x} exp={exp:#010x}"
                break
        dut.imem_valid.value = 0
        await RisingEdge(dut.aclk)

    assert int(dut.bus_error.value) == 0, "Unexpected bus_error on valid imem reads"
    assert mon.errors == 0, f"AXI protocol errors: {mon.errors}"
    dut._log.info(f"IMEM MASTER PASS: {n_tx} random reads, 0 data mismatches, 0 protocol violations")


@cocotb.test()
async def test_dmem_master_random(dut):
    """5,500+ random reads/writes with byte strobes on axi_lite_dmem_master + SLVERR check."""
    cocotb.start_soon(Clock(dut.aclk, 10, units="ns").start())
    rng = random.Random(202602)

    ram = AxiLiteRam(AxiLiteBus.from_prefix(dut, "m_axi"), dut.aclk, dut.aresetn, reset_active_level=False, size=0x10000)
    shadow = bytearray(0x4000)
    for off in range(0, 0x4000, 4):
        w = rng.getrandbits(32)
        shadow[off:off+4] = w.to_bytes(4, "little")
        ram.write_dword(off, w)

    # Random back-pressure on ALL 5 channels
    ram.write_if.aw_channel.set_pause_generator(rand_stall(rng, 0.5))
    ram.write_if.w_channel.set_pause_generator(rand_stall(rng, 0.5))
    ram.write_if.b_channel.set_pause_generator(rand_stall(rng, 0.5))
    ram.read_if.ar_channel.set_pause_generator(rand_stall(rng, 0.5))
    ram.read_if.r_channel.set_pause_generator(rand_stall(rng, 0.5))

    mon = AxiLiteProtocolMonitor(dut, "m_axi", has_write=True)
    cocotb.start_soon(run_proto_monitor(dut, mon))

    dut.aresetn.value = 0
    dut.dmem_valid.value = 0
    dut.dmem_addr.value = 0
    dut.dmem_we.value = 0
    dut.dmem_wstrb.value = 0
    dut.dmem_wdata.value = 0
    for _ in range(5):
        await RisingEdge(dut.aclk)
    dut.aresetn.value = 1
    await RisingEdge(dut.aclk)

    n_tx = int(os.environ.get("DMEM_TX", "5500"))
    n_wr = 0
    n_rd = 0
    for i in range(n_tx):
        off = rng.randrange(0, 0x4000, 4)
        is_wr = rng.random() < 0.5
        dut.dmem_addr.value = off
        dut.dmem_we.value = 1 if is_wr else 0
        if is_wr:
            wdata = rng.getrandbits(32)
            wstrb = rng.randrange(1, 16)
            dut.dmem_wdata.value = wdata
            dut.dmem_wstrb.value = wstrb
            n_wr += 1
        else:
            dut.dmem_wdata.value = 0
            dut.dmem_wstrb.value = 0
            n_rd += 1
        dut.dmem_valid.value = 1
        while True:
            await RisingEdge(dut.aclk)
            if int(dut.dmem_ready.value) == 1:
                if is_wr:
                    for b in range(4):
                        if (wstrb >> b) & 1:
                            shadow[off + b] = (wdata >> (8 * b)) & 0xFF
                else:
                    got = int(dut.dmem_rdata.value)
                    exp = int.from_bytes(shadow[off:off+4], "little")
                    assert got == exp, f"DMEM mismatch tx={i} addr={off:#x} got={got:#010x} exp={exp:#010x}"
                break
        dut.dmem_valid.value = 0
        await RisingEdge(dut.aclk)

    assert int(dut.bus_error.value) == 0, "Unexpected bus_error on valid dmem txns"
    assert mon.errors == 0, f"AXI protocol errors: {mon.errors}"
    dut._log.info(f"DMEM MASTER PASS: {n_tx} random txns (wr={n_wr}, rd={n_rd}), 0 data mismatches, 0 protocol violations")
