"""Corner semantics that no firmware above depends on: IRQ priority, handshakes, full/empty FIFOs."""
import sys, pathlib
sys.path.insert(0, str(pathlib.Path(__file__).parent.parent/"tools"))
from asm import *; from sim import *
def two(a, b="nop"):
    wa, ca, _, _ = assemble(a); wb_, cb, _, _ = assemble(b, origin=len(wa))
    c = Chip([ca, cb]); m = wa + wb_; c.imem[:len(m)] = m
    for e in c.eng: e.restart(); e.en = True
    return c
def run(c, n):
    for _ in range(n): c.clock(0)
def test_irq_set_beats_clear():
    c = two("irq set 3\nh:\njmp h", "irq clear 3\nh:\njmp h"); run(c, 1); assert c.irq == 8
def test_wait_irq_high_consumes_flag():
    c = two("wait 1 irq 2\nset x 9\nh:\njmp h"); run(c, 5); assert c.eng[0].x == 0 and c.eng[0].stalled
    c.irq = 0b110; run(c, 1); assert c.irq == 0b010; run(c, 1); assert c.eng[0].x == 9
def test_wait_irq_low_does_not_touch_flags():
    c = two("wait 0 irq 2\nh:\njmp h", "irq set 2\nh:\njmp h"); run(c, 1); assert c.irq == 4
def test_irq_wait_blocks_until_acknowledged():
    c = two("irq wait 1\nset x 7\nh:\njmp h"); run(c, 10); assert c.irq == 2 and c.eng[0].x == 0
    c.irq = 0; run(c, 2); assert c.eng[0].x == 7 and c.irq == 0
def test_pull_noblock_takes_x():
    c = two("set x 21\nset y 3\npull noblock\nh:\njmp h"); run(c, 4); assert c.eng[0].osr == 21 and c.eng[0].ocnt == 0
def test_pull_block_waits_then_takes_fifo():
    c = two("pull\nh:\njmp h"); run(c, 5); assert c.eng[0].stalled; c.push(0, 77); run(c, 1); assert c.eng[0].osr == 77
def test_push_full():
    for how, stalls in (("block", True), ("noblock", False)):
        c = two(f"set x 5\nmov isr x\npush {how}\nh:\njmp h"); c.eng[0].rx = [1, 2, 3, 4]; run(c, 6)
        assert c.eng[0].rx == [1, 2, 3, 4] and c.eng[0].stalled is stalls
        assert c.eng[0].isr == (5 if stalls else 0)          # noblock drops the word
def test_autopush_full_stalls_without_losing_bits():
    c = two(".cfg autopush 1\n.cfg push_thr 8\nset x 31\nl:\nin x 8\njmp l"); run(c, 40); e = c.eng[0]
    assert len(e.rx) == 4 and e.stalled and e.icnt == 0
    c.pop(0); run(c, 1); assert len(e.rx) == 4 and not e.stalled
def test_iffull_ifempty_are_nops_below_threshold():
    c = two(".cfg push_thr 8\n.cfg pull_thr 8\nset x 1\nin x 7\npush iffull\nin x 1\npush iffull\nout null 7\npull ifempty\nh:\njmp h")
    e = c.eng[0]; e.osr = 0xFF00; e.ocnt = 0; c.push(0, 5); run(c, 3); assert e.rx == []; run(c, 2); assert len(e.rx) == 1
    run(c, 2); assert e.tx == [5] and e.osr == 0xFF00 >> 7
def test_txne_and_pc_moves():
    c = two("jmp txne 3\njmp 0\nset x 1\nset y 6\nmov pc y\nnop\nset x 30\nh:\njmp h"); run(c, 6); assert c.eng[0].y == 0
    c.push(0, 1); run(c, 8); assert c.eng[0].x == 30
def test_side_set_during_stall_and_priority():
    c = two(".side_set 1\nset pins 1 side 0\npull side 1\nh:\njmp h side 0"); run(c, 1); assert c.pin_out == 0
    run(c, 3); assert c.pin_out == 1 and c.eng[0].stalled
def test_engine1_wins_shared_pin():
    c = two("set pins 1\nh:\njmp h", "set pins 0\nh:\njmp h"); run(c, 1); assert c.pin_out == 0
def test_open_drain_never_drives_high():
    c = two("nop"); c.od_mask = 1; c.pin_oe = 3
    for v in range(4): c.pin_out = v; assert c.pad_oe() == (2 | (v & 1 ^ 1)) and not c.pad_out() & 1
def test_wait_timer_is_drift_free_when_late():
    c = two("set y 10\nmov timer null\nl:\nwait timer reload\nset pins 1\nset pins 0\njmp l"); w = []
    for t in range(200):
        c.clock(0); w.append(c.pin_out & 1)
        if t == 60: c.eng[0].delay = 4                       # knock the loop late once
    up = [i for i in range(1, 200) if w[i] > w[i-1]]
    assert len(up) > 15 and sum((u-up[0]) % 10 != 0 for u in up) <= 1
def test_pull_ifempty_exactly_at_threshold_pulls():
    c = two(".cfg pull_thr 8\nout null 8\npull ifempty\nh:\njmp h"); e = c.eng[0]; e.osr = 0; e.ocnt = 0; c.push(0, 5); run(c, 2)
    assert e.osr == 5 and e.tx == []
def test_wait_timer_release_tick():
    c = two("set y 5\nmov timer null\nwait timer\nset pins 1\nh:\njmp h")      # timer reads 0 at tick 2, 5 at tick 7
    run(c, 8); assert c.pin_out == 0; run(c, 1); assert c.pin_out == 1
def test_crc_ignores_multibit_in():
    c = two(".cfg crc_in 1\n.cfg crc_poly 0x8C\nset x 31\nin x 5\nin x 1\nh:\njmp h"); run(c, 2); assert c.eng[0].crc == 0
    run(c, 1); assert c.eng[0].crc == 0x8C
def test_synchronizer_is_two_clocks():
    c = two("in pins 1\nin pins 1\nin pins 1\nin pins 1\nh:\njmp h")
    for v in (1, 0, 0, 0): c.clock(v)
    assert c.eng[0].isr >> 28 == 0b0100                                    # pad level at clock 0 is read at clock 2
def test_isr_count_after_out_and_mov():
    c = two(".cfg push_thr 8\nout isr 3\npush iffull\nout isr 8\npush iffull\nh:\njmp h"); e = c.eng[0]; e.osr = 0xFFFF; e.ocnt = 0
    run(c, 2); assert e.rx == [] and e.icnt == 3; run(c, 2); assert e.rx == [255]
    c = two("in x 9\nmov isr x\nh:\njmp h"); run(c, 2); assert c.eng[0].icnt == 0
def test_computed_jump_costs_one_tick_only():
    c = two("set y 5\nmov pc y\nnop\nnop\nnop\nset pins 1\nh:\njmp h"); run(c, 3); assert c.pin_out == 0; run(c, 1); assert c.pin_out == 1
def test_waiting_engine_keeps_its_prefetched_instruction():
    c = two("pull\nset x 7\nh:\njmp h"); run(c, 3); c.imem[0] = assemble("set x 9")[0][0]; c.push(0, 1); run(c, 2); assert c.eng[0].x == 7
