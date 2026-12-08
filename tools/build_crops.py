"""Build data/crops.lua (the crop table of the if-farm controller) from CropsNH's NEI dumps and Recipe Export.

Usage:  python -I tools/build_crops.py <dump folder> <items.json> [out=data/crops.lua] [--catalysts <crop-planner data.json>]
                                       [--version "cropsnh 2.0.142"]
<dump folder>   NEI > Data Dumps > Crops NH output (cropRegistry.csv)
<items.json>    Recipe Export's item list ("<registry>:<meta>" -> {name, ore = [...]})
--catalysts     optional: a Crop Route Planner data.json; its Seed Generator catalyst names are added per crop

Sub-soil blocks: CropsNH 2.0.142 checks the block under a seed with SubSoilRequirement (loaded by
SubSoilRequirementLoader from CropsNHSubSoilTypes). A stack counts if it is one of the explicitly listed blocks, is in one of
the type's ore dictionary names ("block<Material>", "ore<Material>"), or GT associates it with one of the type's
materials as a block or ore. Here the item keys come from the ore dictionary names in items.json (block<Material> first;
ore<Material> only when a material has no block), plus the explicit vanilla blocks. Anything the farm should not
guess at is reported on stderr.
"""
import csv, json, os, re, sys

CROPS_VERSION = 'cropsnh 2.0.142'
STACK = {'Snowball': 16, 'Egg': 16, 'Ender Pearl': 16}   # everything else here stacks to 64
SOIL_CAP = 10

# --- sub-soil types: text in the dump -> (display name, GT materials, explicit item keys, extra ore dictionary names) -------
# materials are the oredict suffixes ("block" + m, fallback "ore" + m); explicit keys are checked against items.json.
SOILS = {
    'aluminium': ('Block of Aluminium', ['Aluminium', 'Aluminum'], [], []),
    'aluminium or bauxite': ('Block of Aluminium', ['Aluminium', 'Aluminum', 'Bauxite'], [], []),
    'andesite': ('Andesite', [], [], ['stoneAndesite', 'stoneAndesitePolished', 'stoneAndesiteBricks', 'stoneAndesiteChiseled']),
    'ardite': ('Block of Ardite', ['Ardite'], [], []),
    'basalt': ('Basalt', [], [], ['stoneBasalt']),
    'black granite': ('Black Granite', [], [], ['stoneGraniteBlack']),
    'blaze': ('Block of Blaze', [], [], ['blockBlaze']),
    'clay or hardened clay': ('Clay Block', [], ['minecraft:clay:0', 'minecraft:hardened_clay:0', 'minecraft:stained_hardened_clay:0'], ['hardenedClay', 'blockStainedHardenedClay']),
    'cobalt': ('Block of Cobalt', ['Cobalt'], [], []),
    'coal': ('Block of Coal', ['Coal'], [], []),
    'copper': ('Block of Copper', ['Copper'], [], []),
    'deepslate': ('Deepslate', [], ['etfuturum:deepslate:0', 'etfuturum:cobbled_deepslate:0', 'etfuturum:polished_deepslate:0', 'etfuturum:deepslate_bricks:0'], []),
    'diamond': ('Block of Diamond', ['Diamond'], [], []),
    'diorite': ('Diorite', [], [], ['stoneDiorite', 'stoneDioritePolished', 'stoneDioriteBricks', 'stoneDioriteChiseled']),
    'emerald': ('Block of Emerald', ['Emerald'], [], []),
    'end stone': ('End Stone', [], ['minecraft:end_stone:0'], []),
    'red or yellow garnet or garnet sand': ('Block of Garnet', ['GarnetRed', 'GarnetYellow', 'GarnetSand'], [], []),
    'glowstone': ('Glowstone', [], ['minecraft:glowstone:0'], ['stoneGlowstone']),
    'gold': ('Block of Gold', ['Gold'], [], []),
    'granite': ('Granite', [], [], ['stoneGranite', 'stoneGranitePolished', 'stoneGraniteBricks', 'stoneGraniteChiseled']),
    'iridium': ('Block of Iridium', ['Iridium'], [], []),
    'iron': ('Block of Iron', ['Iron'], [], []),
    'knightmetal': ('Block of Knightmetal', ['Knightmetal'], [], []),
    'lapis': ('Block of Lapis Lazuli', ['Lapis'], [], []),
    'lead or galena': ('Block of Lead', ['Lead', 'Galena'], [], []),
    'manganese or pyrolusite': ('Block of Manganese', ['Manganese', 'Pyrolusite'], [], []),
    'marble': ('Marble', [], [], ['stoneMarble']),
    'mica or cupronickel coil': ('Block of Mica', ['Mica'], ['gregtech:gt.blockcasings5:0'], []),
    'naquadah': ('Block of Naquadah', ['Naquadah', 'NaquadahEnriched', 'Naquadria'], [], []),
    'netherrack': ('Netherrack', [], ['minecraft:netherrack:0'], []),
    'nether star': ('Block of Nether Star', ['NetherStar'], [], []),
    'nickel': ('Block of Nickel', ['Nickel'], [], []),
    'olivine': ('Block of Olivine', ['Olivine'], [], []),
    'osmium': ('Block of Osmium', ['Osmium'], [], []),
    'platinum or sheldonite': ('Block of Platinum', ['Platinum', 'Cooperite'], [], []),
    'quicksilver': ('Block of Quicksilver', [], [], ['blockQuicksilver']),
    'red granite': ('Red Granite', [], [], ['stoneGraniteRed']),
    'redstone': ('Block of Redstone', ['Redstone'], [], []),
    'ruby': ('Block of Ruby', ['Ruby'], [], []),
    'sand or sandstone': ('Sand', [], ['minecraft:sand:0', 'minecraft:sandstone:0'], []),
    'sapphire': ('Block of Sapphire', ['Sapphire'], [], []),
    'shadow metal': ('Block of Shadow Metal', ['Shadow'], [], []),
    'silver': ('Block of Silver', ['Silver'], [], []),
    'snow': ('Snow Block', [], ['minecraft:snow:0'], ['blockSnow']),
    'soul sand': ('Soul Sand', [], ['minecraft:soul_sand:0'], ['soulSand', 'soulsand']),
    'steeleaf': ('Block of Steeleaf', ['Steeleaf'], [], []),
    'stone': ('Stone', [], ['minecraft:stone:0', 'minecraft:cobblestone:0', 'minecraft:stonebrick:0', 'minecraft:mossy_cobblestone:0'], ['bricksStone']),
    'sulfur or sphalerite': ('Block of Sulfur', ['Sulfur', 'Sphalerite', 'Galena'], [], []),
    'thaumium': ('Block of Thaumium', ['Thaumium'], [], []),
    'thauminite': ('Block of Thauminite', [], [], ['blockThauminite']),
    'thorium or thorianite': ('Block of Thorium', ['Thorium', 'Thorianit'], [], []),
    'tin': ('Block of Tin', ['Tin'], [], []),
    'titanium, ilmenite, or rutile': ('Block of Titanium', ['Titanium', 'Ilmenite', 'Rutile'], [], []),
    'tungsten, scheelite, or tungstate': ('Block of Tungsten', ['Tungsten', 'Scheelite', 'Tungstate'], [], []),
    'tuff': ('Tuff', [], ['etfuturum:tuff:0'], []),
    'uranium, uranite, or pitchblende': ('Block of Uranium', ['Uranium', 'Uranium235', 'Uranium238', 'Uraninite', 'Pitchblende'], [], []),
    'void': ('Block of Void Metal', ['Void'], [], []),
    'zinc or sphalerite': ('Block of Zinc', ['Zinc', 'Sphalerite'], [], []),
    'skull': ('Skull', [], ['minecraft:skull:0'], ['itemSkull']),
    'mixed crystal cluster': ('Mixed Crystal Cluster', [], ['Thaumcraft:blockCrystal:6'], []),
    'block from space': ('Space Rock', [], [], ['rockSpace']),
}
# --- drops whose display name is shared by several items: the item the crop class registers --------------------------------
# (crop id, name) beats name. Source: com/gtnewhorizon/cropsnh/crops/** in the 2.0.142 jar (addDrop calls), read with CFR.
DROP_BY_CROP = {
    ('cropsnh:brownMushroom', 'Mushroom'): 'minecraft:brown_mushroom:0',
    ('cropsnh:redMushroom', 'Mushroom'): 'minecraft:red_mushroom:0',
    ('cropsnh:clayLily', 'Clay'): 'minecraft:clay_ball:0',
    ('cropsnh:blueGlowshroom', 'Blue Glowshroom'): 'Natura:Glowshroom:2',   # Natura "Glowshroom" block item, meta by colour
}
DROP_BY_NAME = {   # verified against addDrop in the jar
    'Magenta Dye': 'minecraft:dye:13', 'Orange Dye': 'minecraft:dye:14', 'Pink Dye': 'minecraft:dye:9',
    'Light Blue Dye': 'minecraft:dye:12', 'Light Gray Dye': 'minecraft:dye:7', 'Purple Dye': 'minecraft:dye:5',
    'Cyan Dye': 'minecraft:dye:6',
    'Allium': 'minecraft:red_flower:2', 'Poppy': 'minecraft:red_flower:0', 'Dandelion': 'minecraft:yellow_flower:0',
    'Bone': 'minecraft:bone:0', 'Pumpkin': 'minecraft:pumpkin:0', 'Snowball': 'minecraft:snowball:0',
    'Blackberry': 'Natura:berry:2', 'Blueberry': 'Natura:berry:1', 'Raspberry': 'Natura:berry:0',
    'Cotton': 'Natura:barleyFood:3', 'Eyebulb': 'BiomesOPlenty:flowers:13', 'Glowing Coral': 'BiomesOPlenty:coral1:15',
    'Moss': 'BiomesOPlenty:moss:0', 'Fertilizer': 'cropsnh:fertilizer:0',
    'Steeleaf': 'TwilightForest:item.steeleafIngot:0',
    'Green Glowshroom': 'Natura:Glowshroom:0', 'Purple Glowshroom': 'Natura:Glowshroom:1',
    'Glowshroom': 'BiomesOPlenty:mushrooms:3',
    'Ardite Nugget': 'gregtech:gt.metaitem.01:9382', 'Cobalt Nugget': 'gregtech:gt.metaitem.01:9033',
    'Thaumium Nugget': 'gregtech:gt.metaitem.01:9330', 'Void Metal Nugget': 'gregtech:gt.metaitem.01:9970',
    'Coal Dust': 'gregtech:gt.metaitem.01:2535', 'Stone Dust': 'gregtech:gt.metaitem.01:2299',
    'Tiny Pile of Copper Dust': 'gregtech:gt.metaitem.01:35', 'Tiny Pile of Lead Dust': 'gregtech:gt.metaitem.01:89',
    'Tiny Pile of Silver Dust': 'gregtech:gt.metaitem.01:54', 'Tiny Pile of Tin Dust': 'gregtech:gt.metaitem.01:57',
    'Ruby': 'gregtech:gt.metaitem.01:8502', 'Sapphire': 'gregtech:gt.metaitem.01:8503',
    'Apple': 'minecraft:apple:0', 'Coffee': 'ExtraTrees:food:37',   # the name in the dump; harvestcraft's bean is "Coffee Beans"
    'Oak Log': 'minecraft:log:0', 'Spruce Log': 'minecraft:log:1', 'Birch Log': 'minecraft:log:2', 'Jungle Log': 'minecraft:log:3',
    'Acacia Sapling': 'minecraft:sapling:4', 'Dark Oak Sapling': 'minecraft:sapling:5', 'Jungle Sapling': 'minecraft:sapling:3',
}
# oredict-registered drops (OreDictHelper.getCopiedOreStack): the dump gives a name, several mods register one; first guess below
# is reported (the other keys are left out of the data: the controller counts the chosen key only).
GUESS_PRIORITY = ['gregtech', 'minecraft', 'cropsnh', 'BiomesOPlenty', 'Natura', 'witchery', 'harvestcraft', 'Botania']


def rank(key):
    mod = key.split(':')[0]
    return GUESS_PRIORITY.index(mod) if mod in GUESS_PRIORITY else len(GUESS_PRIORITY)


def lua_str(s):
    out = []
    for ch in s:
        o = ord(ch)
        if ch == '\\': out.append('\\\\')
        elif ch == '"': out.append('\\"')
        elif 32 <= o < 127: out.append(ch)
        else: out.append('\\u{%x}' % o)
    return '"' + ''.join(out) + '"'


def lua(v, ind=0):
    pad = '  ' * (ind + 1)
    if v is None: return 'nil'
    if v is True: return 'true'
    if v is False: return 'false'
    if isinstance(v, (int, float)): return repr(v)
    if isinstance(v, str): return lua_str(v)
    if isinstance(v, list):
        if not v: return '{}'
        if all(isinstance(x, str) for x in v) and sum(len(x) for x in v) < 60:
            return '{ ' + ', '.join(lua_str(x) for x in v) + ' }'
        return '{\n' + ''.join(pad + lua(x, ind + 1) + ',\n' for x in v) + '  ' * ind + '}'
    if isinstance(v, dict):
        if not v: return '{}'
        if ind >= 3 or all(not isinstance(x, (dict, list)) for x in v.values()):
            return '{ ' + ', '.join(lkey(k) + ' = ' + lua(x, ind + 1) for k, x in sorted(v.items())) + ' }'
        return '{\n' + ''.join(pad + lkey(k) + ' = ' + lua(x, ind + 1) + ',\n' for k, x in sorted(v.items())) + '  ' * ind + '}'
    raise TypeError(type(v))


def lkey(k):
    return k if re.match(r'^[A-Za-z_]\w*$', k) else '[' + lua_str(k) + ']'


def main():
    args = sys.argv[1:]
    opt = {}
    for flag in ('--catalysts', '--version'):
        if flag in args:
            i = args.index(flag); opt[flag] = args[i + 1]; del args[i:i + 2]
    if len(args) < 2: sys.exit(__doc__)
    folder, items_path = args[0], args[1]
    out = args[2] if len(args) > 2 else 'data/crops.lua'
    version = opt.get('--version', CROPS_VERSION)

    items = json.load(open(items_path, encoding='utf-8'))['items']
    byname, byore = {}, {}
    for k, v in items.items():
        if '#' in k or k.endswith(':32767'): continue   # NBT variants and "any damage" entries are not stacks
        byname.setdefault(v['name'], []).append(k)
        for o in v.get('ore', []): byore.setdefault(o, []).append(k)
    rows = list(csv.DictReader(open(os.path.join(folder, 'cropRegistry.csv'), encoding='utf-8')))
    cat = {}
    if '--catalysts' in opt:
        for c in json.load(open(opt['--catalysts'], encoding='utf-8'))['crops']:
            if c.get('sgc'): cat[c['id']] = [n for n, _ in c['sgc']]

    notes = {'guessed': [], 'unresolved': [], 'nbt': [], 'soil_missing': [], 'soil_ore_only': []}
    item_tab = {}

    def use(key, name=None):
        v = items.get(key)
        item_tab[key] = {'name': name or (v['name'] if v else key), 'stack': STACK.get(name or (v['name'] if v else ''), 64)}

    def resolve(cid, name):
        """-> (key, alts) or (None, [])"""
        if name.startswith('Mana Bean{'):
            notes['nbt'].append(cid + ': ' + name + ' -> Thaumcraft:ItemManaBean:0 (NBT dropped)')
            return 'Thaumcraft:ItemManaBean:0', []
        k = DROP_BY_CROP.get((cid, name)) or DROP_BY_NAME.get(name)
        if k:
            if k not in items: notes['unresolved'].append('%s: %s -> %s is not in items.json' % (cid, name, k))
            return k, []
        c = byname.get(name, [])
        if len(c) == 1: return c[0], []
        if not c: return None, []
        c = sorted(c, key=lambda x: (rank(x), x))
        notes['guessed'].append('%s: %s -> %s (also %s)' % (cid, name, c[0], ', '.join(c[1:4]) + (' ...' if len(c) > 4 else '')))
        return c[0], c[1:4]

    soil_cache = {}

    def soil_for(req):
        if req in soil_cache: return soil_cache[req]
        if req not in SOILS: sys.exit('unknown sub-soil text: ' + req)
        label, mats, explicit, ores = SOILS[req]
        keys, used_ores = [], []
        for k in explicit:
            if k in items: keys.append(k)
            else: notes['soil_missing'].append('%s: %s not in items.json' % (req, k))
        extra = []
        for o in ores:
            used_ores.append(o); extra += sorted(byore.get(o, []), key=lambda x: (rank(x), x))
        for m in mats:
            b = byore.get('block' + m, [])
            used_ores.append('block' + m)
            if not b:
                o = byore.get('ore' + m, [])
                if o:
                    used_ores.append('ore' + m)
                    notes['soil_ore_only'].append('%s: no block of %s; ore items used' % (req, m))
                    b = o
                elif m not in ('Aluminum', 'Uranium238'):   # alias spellings with no items
                    notes['soil_missing'].append('%s: material %s has no block or ore item' % (req, m))
            extra += sorted(b, key=lambda x: (rank(x), x))
        for k in extra:
            if k not in keys: keys.append(k)
        keys = keys[:SOIL_CAP]
        if not keys: notes['soil_missing'].append(req + ': no item keys at all')
        for k in keys: use(k)
        soil_cache[req] = (label, keys, used_ores)
        return soil_cache[req]

    crops = {}
    skipped = []
    for r in rows:
        cid = r['ID']
        if not r['Drop Table'].strip():
            skipped.append(cid); continue
        drops, seen = [], set()
        for part in r['Drop Table'].split(' | '):
            m = re.match(r'(\d+) x (.*) @ ([\d.]+)%$', part)
            if not m: sys.exit('bad drop %r in %s' % (part, cid))
            name = m.group(2)
            key, alts = resolve(cid, name)
            if key is None:
                notes['unresolved'].append('%s: %s' % (cid, name)); continue
            if key in seen: continue
            seen.add(key)
            nm = 'Mana Bean' if name.startswith('Mana Bean{') else name
            use(key, nm)
            drops.append(key)      # a drop is just its item key: name and stack size are in items / stacks
        crop = {'name': r['Name'], 'seed': 'cropsnh:genericSeed:0#' + cid, 'drops': drops,
                'minTier': int(r['Min Seed Bed Tier'] or -1)}
        for g in r['Growth Requirements'].split(' | '):
            m = re.match(r'Needs (?:a block of |a )(.+?) under it to grow$', g)
            if m:
                label, keys, ores = soil_for(m.group(1))
                crop['soil'] = keys; crop['soilName'] = label; crop['soilOre'] = ores
        if cid in cat: crop['catalyst'] = cat[cid]
        crops[cid] = crop

    # compact, to save the main computer's memory: items[key] = display name, stacks[key] = stack size when not 64
    stacks = {k: v['stack'] for k, v in item_tab.items() if v['stack'] != 64}
    items = {k: v['name'] for k, v in item_tab.items()}
    doc = {'version': version, 'crops': crops, 'items': items, 'stacks': stacks}
    text = '-- generated by tools/build_crops.py from CropsNH dumps and Recipe Export; do not edit\nreturn ' + lua(doc) + '\n'
    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
    with open(out, 'w', encoding='ascii', newline='\n') as f: f.write(text)
    nd = sum(len(c['drops']) for c in crops.values())
    print('crops %d (skipped without drops: %s), drops %d, items %d, with sub-soil %d' % (
        len(crops), ', '.join(skipped), nd, len(item_tab), sum(1 for c in crops.values() if 'soil' in c)), file=sys.stderr)
    for k, v in notes.items():
        print('-- %s (%d)' % (k, len(v)), file=sys.stderr)
        for x in v: print('   ' + x, file=sys.stderr)


main()
