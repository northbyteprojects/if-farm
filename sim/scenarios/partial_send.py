"""A storage backend that sends only part of what was asked the first time (AE2: nil, "moved x of y", x): the farm
sends only the rest, so the seeds are not delivered twice. The LP backend is wrapped to behave that way."""
import rigs

NAME = "partial send tops up the rest only"

WRAP = '''
local real = lp.send
local first = true
function lp.send(itemKey, n, farmName)
  if first and n > 10 then
    first = false
    local part = math.floor(n / 2)
    local ok, err = real(itemKey, part, farmName)
    if not ok then return nil, err end
    return nil, string.format("moved %d of %d", part, n), part
  end
  return real(itemKey, n, farmName)
end
return lp
'''


def run():
    r = rigs.base_rig(farms=1, robots=1, tier=2, seeds=60, start_main=False)
    rig = r.rig
    rig.need("src/mod/farms.lua", "src/mod/stock_lp.lua")
    src = rig.read("src/mod/stock_lp.lua").decode().replace("\r\n", "\n")
    assert src.rstrip().endswith("return lp")
    r.main.hdd.put("/ifarm/src/mod/stock_lp.lua", src.rstrip()[:-len("return lp")] + WRAP)
    r.main.start()
    f = r.farms[0]
    w = rig.world
    rig.run_until(lambda: f.mode == "farm" and f.seed_count > 0 or bool(rig.sim.errors), timeout=900,
                  what="the farm to run\n" + rig.screen_text(r.main)[:900])
    rig.assert_no_crash()
    rig.run(60)
    in_storage = w.storage.count_key("cropsnh:genericSeed:0#cropsnh:carrot")
    assert f.seed_count + in_storage == 60, "seeds: %d in the farm + %d in storage != 60" % (f.seed_count, in_storage)
    assert f.seed_count >= 58, "only %d seeds loaded" % f.seed_count
    assert not rig.screen_has(r.main, "send failed"), "the farm reported a failed send"
