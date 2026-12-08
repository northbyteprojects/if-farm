"""A crop whose product is also its sub-soil (Andesite Lily: drops Andesite, grows on Andesite). Storage holds the
blocks in one pile, so the product count leaves out the blocks kept back as sub-soil: with 362 Andesite in storage
and an MV farm (225 beds, 226 blocks kept with the spare) the Resources page shows 136, the product is below its min of 200 and gets grown; once
the farm holds its 225 blocks, nothing is reserved any more and all Andesite in storage counts."""
import rigs
import world as W

NAME = "a product that is also a sub-soil: the sub-soil reserve does not count as product"


def stock_cell(m, name):
    for l in m.screen.lines():
        if l.startswith(name + " "):
            return int(l.split()[len(name.split())])
    return None


def run():
    crops = [("cropsnh:andesiteLily", "Andesite Lily", "Botania:stone:0", "Andesite")]
    r = rigs.base_rig(farms=1, robots=0, tier=2, crops=crops, seeds=300, start_main=False,
                      resources='["Andesite"] = { min = 200, stop = 400, priority = 50 },')
    rig, m, w = r.rig, r.main, r.rig.world
    andesite = W.Item("Botania:stone", 0, "Andesite")
    w.add_crop("cropsnh:andesiteLily", "Andesite Lily", [(andesite, 0.2)], soil=[andesite])
    w.storage.add(andesite, 362)
    pipe = list(w.pipes.values())[0]
    m.start()
    rig.wait_text(m, "Overview", timeout=60)
    rig.press(m, ord("2"), 3)
    rig.run(3)
    n = stock_cell(m, "Andesite")
    assert n is not None and n < 200, "Andesite shows %s in stock: the sub-soil reserve was counted as product" % n
    rig.run_until(lambda: any("stone" in k for k, c in pipe.requests), timeout=300,
                  what="Andesite Lily to be loaded (its Andesite as sub-soil)")
    sent = sum(c for k, c in pipe.requests if "stone" in k)
    assert sent >= 200, "only %d Andesite sent as sub-soil" % sent
    rig.assert_no_crash()
    rig.warn("Andesite shown %d before loading; %d sent as sub-soil" % (n, sent))


def run_zero():
    """With the product at stop = 0 (not grown) the blocks are still kept back as sub-soil: the seeds are there."""
    crops = [("cropsnh:andesiteLily", "Andesite Lily", "Botania:stone:0", "Andesite")]
    r = rigs.base_rig(farms=1, robots=0, tier=2, crops=crops, seeds=300, start_main=False,
                      resources='["Andesite"] = { min = 0, stop = 0, priority = 50 },')
    rig, m, w = r.rig, r.main, r.rig.world
    andesite = W.Item("Botania:stone", 0, "Andesite")
    w.add_crop("cropsnh:andesiteLily", "Andesite Lily", [(andesite, 0.2)], soil=[andesite])
    w.storage.add(andesite, 362)
    m.start()
    rig.wait_text(m, "Overview", timeout=60)
    rig.press(m, ord("2"), 3)
    rig.run(3)
    n = stock_cell(m, "Andesite")
    assert n == 136, "with stop 0 Andesite shows %s, expected 136 (362 less the 226 kept as sub-soil)" % n


_run_main = run


def run():
    _run_main()
    run_zero()
