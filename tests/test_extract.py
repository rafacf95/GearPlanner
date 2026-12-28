"""Testes do extrator da base embutida (tools/extract_data.py).

Monta um QuestieDB e um EG Link mínimos numa pasta temporária, roda o extrator e lê os
Data/*.lua gerados num Lua 5.1 (lupa). Roda sozinho (python tests\\test_extract.py) e
também pelo tests\\run.py.
"""

import base64
import json
import os
import struct
import sys
import tempfile
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))

import extract_data as X  # noqa: E402


# ----------------------------------------------------------------------------
# CBOR (codificador mínimo para montar os dados de exemplo)
# ----------------------------------------------------------------------------

def _head(major, n):
    if n < 24:
        return bytes([major << 5 | n])
    if n < 256:
        return bytes([major << 5 | 24, n])
    if n < 65536:
        return bytes([major << 5 | 25]) + struct.pack(">H", n)
    if n < 2 ** 32:
        return bytes([major << 5 | 26]) + struct.pack(">I", n)
    return bytes([major << 5 | 27]) + struct.pack(">Q", n)


def cbor(v):
    if v is None:
        return bytes([0xF6])
    if isinstance(v, bool):
        return bytes([0xF5 if v else 0xF4])
    if isinstance(v, int):
        return _head(0, v) if v >= 0 else _head(1, -1 - v)
    if isinstance(v, float):
        return bytes([0xFB]) + struct.pack(">d", v)
    if isinstance(v, str):
        raw = v.encode("utf-8")
        return _head(2, len(raw)) + raw     # o QuestieDB guarda nomes como byte strings
    if isinstance(v, list):
        return _head(4, len(v)) + b"".join(cbor(x) for x in v)
    if isinstance(v, dict):
        return _head(5, len(v)) + b"".join(cbor(k) + cbor(x) for k, x in v.items())
    raise TypeError(v)


def b64(data, compress=False):
    raw = cbor(data)
    return base64.b64encode(zlib.compress(raw) if compress else raw).decode()


# ----------------------------------------------------------------------------
# Dados de exemplo
# ----------------------------------------------------------------------------

def make_questie(folder):
    lines = ["## Interface: 16001", "## Version: 9.9.9", "## X-Mode: baked", "## X-BUILD-COMMIT: abcdef0123456789"]

    def entity(name, rows):
        lines.append("## X-%s-IDS: %s" % (name, b64(sorted(rows), compress=True)))
        for id_, (scalar, tables) in sorted(rows.items()):
            lines.append("## X-%s-%d-S: %s" % (name, id_, b64(scalar)))
            for idx, value in tables.items():
                lines.append("## X-%s-%d-%d: %s" % (name, id_, idx, b64(value)))

    items = {
        100: ({1: "Boss Blade", 9: 60, 12: 2, 13: 7}, {2: [1], 6: [10]}),
        105: ({1: "Boss Boots", 12: 4, 13: 2}, {2: [1]}),
        101: ({1: "Iron Helm", 12: 4, 13: 4}, {}),
        102: ({1: "Plans: Iron Helm", 12: 9, 13: 4}, {14: [2]}),
        103: ({1: "Common Ring", 12: 4, 13: 0}, {2: [21, 22, 23, 24, 25, 26, 27]}),
        104: ([ "Old Reward", None, None, None, None, None, None, None, None, None, None, 4, 1], {6: [11]}),
        106: ({1: "Potion", 12: 0, 13: 1}, {2: [1]}),
        107: ({1: "Boxed Gloves", 12: 4, 13: 4}, {4: [400]}),     # vem dentro da caixa 400
        108: ({1: "Formula: Enchant Boots - Test Agility", 12: 9, 13: 8}, {14: [2]}),
        109: ({1: "Test Armor Kit", 12: 0, 13: 8}, {14: [2]}),
        110: ({1: "Scroll of Test Agility", 12: 0, 13: 8}, {}),
        111: ({1: "Test Signet", 12: 0, 13: 8}, {6: [11]}),       # aplica no ombro; o item 112 não existe
        # Itens novos do Forever sem classe no Questie: a classe vem da tabela Item do cliente
        113: ({1: "Raid Gauntlets"}, {2: [1]}),     # armadura no cliente
        114: ({1: "Raid Shard"}, {2: [1]}),         # classe 15 no cliente: fica de fora
        115: ({1: "Raid Ring", 12: 4, 13: 0}, {}),  # drop de NPCs que só o EG conhece (instâncias novas)
        400: ({1: "Glove Box", 12: 15, 13: 0}, {}),
    }
    entity("Item", items)
    npcs = {
        1: ({1: "Boss One", 6: 1, 9: 10029, 13: "AH"}, {}),     # 10029 = apelido de 1581 (The Deadmines)
        2: ({1: "Smith", 6: 0, 9: 12, 13: "H"}, {}),
        4: ({1: "Quest Taker", 6: 0, 9: 12}, {}),
    }
    for n in range(21, 28):
        npcs[n] = ({1: "Mob %d" % n, 6: 0, 9: 12}, {})
    entity("Npc", npcs)
    quests = {
        9: ({1: "Quest Nine", 6: 0}, {}),
        10: ({1: "Quest Ten", 6: 178, 7: 2}, {2: [[2], []], 3: [[4], []], 13: [9],
                                              10: [None, None, [[105, None, 0], [106, None, 0]]]}),
        # Pré-requisitos: 11 pede TODAS (14 e 15); 15 pede UMA de 16 ou 17
        11: ({1: "Quest Eleven"}, {12: [14, 15]}),
        # 14: grupo com ID negativo (-19 = a 19, obrigatória) e membro com exclusiveTo (20 ou 21)
        14: ({1: "Branch A"}, {12: [-19, 20]}),
        15: ({1: "Branch B"}, {13: [16, 17]}),
        # 16 sem pré-requisito próprio, mas é a próxima de 22 e de 23: uma delas
        16: ({1: "Alliance Start"}, {}),
        17: ({1: "Horde Start"}, {}),
        19: ({1: "Must Do"}, {}),
        20: ({1: "Shard A"}, {16: [21]}),
        21: ({1: "Shard B"}, {16: [20]}),
        22: ({1: "Breadcrumb One"}, {22: 16}),
        23: ({1: "Breadcrumb Two"}, {22: 16}),
    }
    entity("Quest", quests)
    entity("Object", {})
    # ptBR: coluna 1 (nome) alinhada aos IDs em ordem
    npc_ids = sorted(npcs)
    names = [("Chefe Um" if i == 1 else None) for i in npc_ids]
    lines.append("## X-l10n-ptBR-Npc: ~2~")
    block = base64.b64encode(zlib.compress(cbor([names, [None] * len(npc_ids)]))).decode()
    half = len(block) // 2
    lines.append("## X-l10n-ptBR-Npc-1: " + block[:half])      # valor em pedaços
    lines.append("## X-l10n-ptBR-Npc-2: " + block[half:])
    quest_ids = sorted(quests)
    item_ids = sorted(items)
    lines.append("## X-l10n-ptBR-Item: " + base64.b64encode(zlib.compress(cbor(
        [[("Lâmina do Chefe" if i == 100 else None) for i in item_ids]]))).decode())
    lines.append("## X-l10n-ptBR-Quest: " + base64.b64encode(zlib.compress(cbor(
        [[("Missão Dez" if q == 10 else None) for q in quest_ids]]))).decode())
    os.makedirs(folder)
    with open(os.path.join(folder, "QuestieDB_Forever.toc"), "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines) + "\n")
    zones = os.path.join(folder, "support", "Forever", "Zones")
    os.makedirs(zones)
    with open(os.path.join(zones, "dungeons.lua"), "w", encoding="utf-8") as fh:
        fh.write('local dungeons = {\n    [1581] = {"The Deadmines",{10029},40,{{40, 42.5, 71.7}}},\n'
                 '    [ZoneDB.zoneIDs.SCHOLOMANCE] = {"Scholomance",nil,28,{}},\n'
                 '    [3606] = {"Hyjal Summit",nil,440,{}},\n}\n')
    with open(os.path.join(zones, "instanceIdToAreaId.lua"), "w", encoding="utf-8") as fh:
        fh.write("ZoneDB.instanceIdToAreaId = {\n    [36] = ZoneDB.zoneIDs.THE_DEADMINES,\n    [289] = 2057,\n}\n")
    enum = os.path.join(folder, "src", "corrections", "enum")
    os.makedirs(enum)
    with open(os.path.join(enum, "zones.lua"), "w", encoding="utf-8") as fh:
        fh.write("zoneIDs = {\n  THE_DEADMINES = 1581,\n  SCHOLOMANCE = 2057,\n}\n")


def make_eglink(repo):
    def put(build, name, data):
        path = os.path.join(repo, "data", "wowf", build)
        os.makedirs(path, exist_ok=True)
        with open(os.path.join(path, name), "w", encoding="utf-8") as fh:
            json.dump(data, fh)

    put("1.60.1.100", "loot.json", {
        "sources": {
            "npc:1": {"windows": 18, "items": {"100": {"drops": 3}}},
            "npc:1|group": {"windows": 2, "items": {"100": {"drops": 1}}},
            "npc:3": {"windows": 4, "items": {"300": {"drops": 1}},
                      "positions": [{"instance": 289, "uiMap": 0}]},
            "object:500|spell:3365": {"windows": 2, "items": {"105": {"drops": 1}}},
            "npc:31|group": {"windows": 1, "items": {"115": {"drops": 1}}},
            "npc:32|group": {"windows": 1, "items": {"115": {"drops": 1}}},
            "npc:33|group": {"windows": 1, "items": {"115": {"drops": 1}}},
        },
        "kills": {"npc:1": {"deaths": 20, "empty": 0, "unknown": 0},
                  "npc:1|group": {"deaths": 5, "empty": 5}},
        "rolls": {"encounter:7|threshold:2": {"kills": 3, "items": {"301": {"drops": 1}}}},
    })
    put("1.60.1.100", "encounters.json", {"encounters": {"7": {"name": "Big Boss", "bosses": [8]},
                                                          "9": {"name": "Summit Boss", "map": 2981, "bosses": [32]}}})
    # Mapa do combat log: instâncias que o Questie não liga a uma área
    put("1.60.1.100", "creatures.json", {"creatures": {
        "31": {"combatLog": {"positions": [{"map": 3052, "x": 1.0}]}},
        "33": {"combatLog": {"positions": [{"map": 2959, "x": 1.0}]}}}})
    put("1.60.1.100", "quests.enUS.json", {"quests": {
        "11": {"title": "Quest Eleven (old)", "rewards": {"items": [{"itemId": 999, "count": 1}]}},
        "13": {"title": "Box Quest", "objectives": [{"type": "item", "objectId": 105}],
               "rewards": {"items": [{"itemId": 400, "count": 1}]}},
        "12": {"title": "Forever Quest", "raceMask": "FFFFFFFFFFFFFFFF", "nextQuestId": 13,
               "objectives": [{"type": "item", "objectId": 101}, {"type": "monster", "objectId": 3}],
               "rewards": {"choices": [{"itemId": 300, "count": 1}]}},
    }})
    put("1.60.1.100", "creature_details.enUS.json", {"creatures": {
        "3": {"name": "Forever Mob", "classification": 1}, "8": {"name": "Big Boss", "classification": 1},
        "31": {"name": "Barrow Boss", "classification": 3}, "32": {"name": "Summit Boss", "classification": 1},
        "33": {"name": "Dalaran Mage", "classification": 1}}})
    put("1.60.1.100", "object_details.enUS.json", {"objects": {"500": {"name": "Old Chest"}}})
    put("1.60.1.100", "item_hotfixes.enUS.json", {"items": {"300": {"status": "valid", "name": "Forever Ring"},
                                                             "302": {"status": "invalid"}}})
    put("1.60.1.100", "npcs.json", {"npcs": {"6": {"name": "Forever Giver", "side": "Alliance", "takes": {"12": {}}},
                                            "7": {"name": "Forever Starter", "offers": {"12": {}}}}})
    # Versão mais nova: o título novo vence
    put("1.60.1.200", "quests.enUS.json", {"quests": {
        "11": {"title": "Quest Eleven", "rewards": {"items": [{"itemId": 999, "count": 1}]}}}})
    put("1.60.1.200", "trainers.json", {"trainers": {"9": {"name": "Enchant Trainer", "services": {
        "500": {"name": "Enchant Boots - Test Agility", "skillRank": 250}}}}})
    put("1.60.1.200", "vendors.json", {"vendors": {"2": {"name": "Smith", "entries": {
        "item:102": {"itemId": 102}}}}})


def make_wago(folder, build):
    """Tabelas do cliente (CSV) mínimas: um encantamento de profissão (com receita, pergaminho e treinador),
    um kit de armadura e um feitiço de teste (QA)."""
    path = os.path.join(folder, build)
    os.makedirs(path)

    def table(name, header, rows):
        with open(os.path.join(path, name + ".csv"), "w", encoding="utf-8", newline="") as fh:
            fh.write(",".join(header) + "\n")
            for row in rows:
                fh.write(",".join('"%s"' % v if isinstance(v, str) else str(v) for v in row) + "\n")

    table("SpellEffect", ["ID", "SpellID", "EffectIndex", "Effect", "EffectAura", "EffectBasePointsF",
                          "EffectMiscValue_0", "EffectMiscValue_1", "EffectTriggerSpell"],
          [(1, 500, 0, 53, 0, 0, 1887, 0, 0), (2, 13823, 0, 6, 29, 7, 1, 0, 0),
           (3, 600, 0, 53, 0, 0, 8481, 0, 0), (4, 700, 0, 53, 0, 0, 1887, 0, 0),
           (5, 800, 0, 53, 0, 0, 1887, 0, 0), (6, 900, 0, 53, 0, 0, 1887, 0, 0),
           (7, 1000, 0, 53, 0, 0, 1887, 0, 0), (8, 1100, 0, 53, 0, 0, 1887, 0, 0)])
    boots, kit = 1 << 8, (1 << 5) | (1 << 7) | (1 << 8) | (1 << 10) | (1 << 20)
    table("SpellEquippedItems", ["ID", "SpellID", "EquippedItemClass", "EquippedItemInvTypes", "EquippedItemSubclass"],
          [(1, 500, 4, boots, 0), (2, 600, 4, kit, 0), (3, 700, 4, boots, 0),
           (4, 800, 2, 0, (1 << 1) | (1 << 8)),   # arma de duas mãos (machado, espada)
           (5, 900, 4, 0, 1 << 6),                # escudo
           (6, 1000, 4, 1 << 3, 0), (7, 1100, 4, 1 << 3, 0)])   # ombro
    table("SpellName", ["ID", "Name_lang"],
          [(500, "Enchant Boots - Test Agility"), (600, "Test Armor Kit"), (700, "QAEnchant Boots"),
           (800, "Enchant 2H Weapon - Test"), (900, "Enchant Shield - Test"),
           (1000, "Test Signet"), (1100, "Unknown Rune")])
    header = ["ID", "Name_lang", "Effect_0", "Effect_1", "Effect_2", "EffectPointsMin_0", "EffectPointsMin_1",
              "EffectPointsMin_2", "EffectArg_0", "EffectArg_1", "EffectArg_2"]
    table("SpellItemEnchantment", header,
          [(1887, "Agility +7", 3, 0, 0, 0, 0, 0, 13823, 0, 0),
           (8481, "Stamina +$k2 and Armor +$k1", 4, 5, 0, 16, 2, 0, 0, 7, 0)])
    table("SpellItemEnchantment.ptBR", header,
          [(1887, "Agilidade +7", 3, 0, 0, 0, 0, 0, 13823, 0, 0)])
    table("SkillLineAbility", ["ID", "SkillLine", "Spell", "MinSkillLineRank"],
          [(1, 333, 500, 1), (2, 333, 800, 1), (3, 333, 900, 1)])
    table("ItemEffect", ["ID", "TriggerType", "SpellID"], [(1, 6, 500), (2, 0, 600), (3, 0, 500), (4, 0, 1000), (5, 0, 1100)])
    table("Item", ["ID", "ClassID", "SubclassID"], [(113, 4, 4), (114, 15, 0), (100, 0, 0)])
    table("Map", ["ID", "MapName_lang", "InstanceType", "AreaTableID"],
          [(3052, "The Barrow Deeps", 2, 0), (2981, "Hyjal Summit", 2, 0), (2959, "City of Dalaran", 1, 16544),
           (0, "Eastern Kingdoms", 0, 0)])
    table("ItemXItemEffect", ["ID", "ItemEffectID", "ItemID"], [(1, 1, 108), (2, 2, 109), (3, 3, 110), (4, 4, 111), (5, 5, 112)])


# ----------------------------------------------------------------------------
# Testes
# ----------------------------------------------------------------------------

def load_data(out_dir, locale):
    from lupa import lua51
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute('function GetLocale() return "%s" end' % locale)
    ns = lua.table()
    for name in ("Data.lua", "Items.lua", "Npcs.lua", "Quests.lua", "Places.lua", "Names.lua", "Enchants.lua",
                 "L10n_ptBR.lua"):
        with open(os.path.join(out_dir, name), encoding="utf-8") as fh:
            chunk = lua.execute("return function(src, ns) return assert(loadstring(src))('GearPlanner', ns) end")
            chunk(fh.read(), ns)
    return ns.GearData


def run(verbose=False):
    results = []

    def check(name, cond, detail=""):
        results.append((name, bool(cond), detail))

    with tempfile.TemporaryDirectory() as tmp:
        qfolder, egrepo, out, wago = (os.path.join(tmp, n) for n in ("QuestieDB", "eg", "Data", "wago"))
        make_questie(qfolder)
        make_eglink(egrepo)
        make_wago(wago, "1.60.1.200")
        import io
        import contextlib
        with contextlib.redirect_stdout(io.StringIO()):
            X.main(["--questie", qfolder, "--eglink", egrepo, "--out", out, "--wago", wago, "--offline"])
        D = load_data(out, "ptBR")
        items, npcs, quests = D["items"], D["npcs"], D["quests"]

        # cbor: meia precisão e linha em lista
        check("cbor meia precisão", X.cbor_decode(bytes([0xF9, 0x3C, 0x00])) == 1.0)
        check("linha escalar em lista", X.as_row(["a", None, 3]) == {1: "a", 2: None, 3: 3})
        # drops: união + chance só com janelas suficientes, sem os corpos de grupo na parte vazia
        check("drop com chance e quest", items[100] == "d1:20,q10~q", items[100])
        check("drop único + objeto do EG", items[105] == "d1~q,o500~e", items[105])
        check("drop do mundo", items[103] == "w7~q", items[103])
        check("não equipável fica de fora", items[106] is None)
        check("sem classe no Questie: usa a do cliente", items[113] == "d1~q", items[113])
        check("sem classe no Questie e não equipável no cliente fica de fora", items[114] is None, items[114])
        check("classe do Questie vence a do cliente", items[100] is not None)
        # Instâncias novas: área do cliente, dungeon com o mesmo nome ou área própria
        zones = D["zones"]
        check("drop de NPCs só do EG", items[115] == "d31~e,d32~e,d33~e", items[115])
        check("instância sem área: área própria com o nome do cliente",
              npcs[31][2] == X.SYNTHETIC_AREA + 3052 and zones[X.SYNTHETIC_AREA + 3052] == "The Barrow Deeps"
              and npcs[31][3] == 1, tuple(npcs[31].values()))
        check("instância pelo nome da dungeon (mapa do encontro)", npcs[32][2] == 3606 and npcs[32][3] == 1,
              tuple(npcs[32].values()))
        check("instância com área no cliente", npcs[33][2] == 16544 and zones[16544] == "City of Dalaran",
              tuple(npcs[33].values()))
        # quest descrita pelo EG sem o item: a recompensa do Questie cai
        check("recompensa que o servidor não lista sai", items[104] is None, items[104])
        # crafting pelo nome da receita; a receita tem a própria origem
        check("item feito aponta a receita", items[101] == "r102", items[101])
        check("origem da receita (vendedor nas duas)", items[102] == "v2", items[102])
        check("receita: profissão e nome", D["recipes"][102][1] == 4 and D["recipes"][102][2] == "Plans: Iron Helm")
        # itens só do EG: recompensa de quest e rolagem de boss (boss do encontro)
        check("item só do EG (quest + drop)", items[300] == "d3~e,q12~e", items[300])
        check("rolagem vira drop do boss", items[301] == "d8~e", items[301])
        # npcs: zona normalizada (apelido -> principal), boss pela regra da dungeon e pelo encontro
        check("boss de dungeon (único a derrubar 2+)", tuple(npcs[1].values()) == ("Boss One", 1581, 1, ""),
              tuple(npcs[1].values()))
        check("boss do encontro do EG", npcs[8][3] == 1)
        check("zona pela instância do EG", npcs[3][2] == 2057, npcs[3][2])
        check("vendedor não é boss", npcs[2][3] == 0)
        check("facção amiga do Questie (só uma)", npcs[2][4] == "H" and npcs[1][4] == "", (npcs[2][4], npcs[1][4]))
        check("facção amiga do EG (side)", npcs[6][4] == "A", npcs[6][4])
        # quests: chain, quem recebe, máscaras, título mais novo e cadeia pelo nextQuestId
        q10 = tuple(quests[10].values())
        check("quest do Questie com chain, quem inicia e o equipamento que pede (poção fora)",
              q10 == ("Quest Ten", 4, 178, 2, 9, 2, "105"), q10)
        check("ancestral da chain incluído", quests[9][1] == "Quest Nine")
        check("quest do EG: quem recebe e raças (todas = 0)", tuple(quests[12].values()) == ("Forever Quest", 6, 0, 0, 0, 7, "101"),
              tuple(quests[12].values()))
        # pré-requisitos com vários passos: todas = {a,b}; uma delas = {a,b,any=true}; os ramos entram na base
        check("quest com grupo de pré-requisitos (todas)", 11 in quests and quests[11][5] is not None
              and tuple(quests[11][5].values()) == (14, 15), quests[11][5] if 11 in quests else None)
        any_of = quests[15][5] if 15 in quests else None
        check("pré-requisito com opções (uma delas)", any_of is not None and any_of[1] == 16 and any_of[2] == 17
              and any_of["any"] is True, any_of)
        check("quests dos ramos incluídas", all(q in quests for q in (14, 15, 16, 17)))
        group = quests[14][5] if 14 in quests else None
        check("grupo: ID negativo vira a própria quest; membro com exclusiveTo vira {a,x}",
              group is not None and group[1] == 19 and tuple(group[2].values()) == (20, 21), group)
        check("quests do grupo e a exclusiva incluídas", all(q in quests for q in (19, 20, 21)))
        crumbs = quests[16][5] if 16 in quests else None
        check("próxima de várias quests (sem pré-requisito próprio): uma delas",
              crumbs is not None and crumbs[1] == 22 and crumbs[2] == 23 and crumbs["any"] is True, crumbs)
        check("NPCs que recebem e iniciam entram na tabela", all(npcs[n] is not None for n in (4, 6, 7)))
        check("objeto com nome do EG", D["objects"][500] == "Old Chest")
        check("dungeons por constante", D["zones"][2057] == "Scholomance" and D["zones"][1581] == "The Deadmines")
        # traduções: valor em pedaços e só no cliente ptBR
        check("tradução de NPC (pedaços)", D["l10n"]["npcs"][1] == "Chefe Um")
        check("tradução de quest", D["l10n"]["quests"][10] == "Missão Dez")
        # pesquisa pelo nome: equipáveis do Questie (com nível), itens só do EG; receita/poção fora
        names, levels = D["names"], D["levels"]
        check("nome para pesquisa", names[100] == "Boss Blade" and levels[100] == 60, (names[100], levels[100]))
        check("equipável sem origem também entra", names[101] == "Iron Helm")
        check("item só do EG pelo nome do servidor", names[300] == "Forever Ring" and levels[300] is None)
        check("receita e poção fora da pesquisa", names[102] is None and names[106] is None)
        check("nome do item em ptBR", D["l10n"]["items"][100] == "Lâmina do Chefe")
        # caixa: o item aponta a caixa; a caixa tem a própria origem (a quest, que pede o original)
        check("item dentro de caixa", items[107] == "c400", items[107])
        check("origem da caixa", items[400] == "q13~e", items[400])
        check("nome da caixa", D["containers"][400] == "Glove Box")
        check("quest da caixa com o equipamento que pede", quests[13][7] == "105", quests[13][7])
        # encantamentos: profissão (nível do treinador), treinador, receita; kit que aplica; QA e pergaminho fora
        options = [tuple(o.values()) for o in D["enchantOptions"].values()]
        check("opção da profissão (com classe e máscaras do item)",
              options[0] == (500, 1887, "8", "Enchant Boots - Test Agility", "p333:250,t9,f108", 4, 256, 0),
              options[0] if options else None)
        check("kit que aplica em 4 espaços", options[1] == (600, 8481, "5,7,8,10", "Test Armor Kit", "u109", 4,
              (1 << 5) | (1 << 7) | (1 << 8) | (1 << 10) | (1 << 20), 0), options[1] if len(options) > 1 else None)
        check("arma de duas mãos: só a mão principal", options[2][2] == "16" and options[2][5] == 2,
              options[2] if len(options) > 2 else None)
        check("escudo: a mão secundária", options[3][2] == "17" and options[3][7] == 64,
              options[3] if len(options) > 3 else None)
        check("ombro pelo item que aplica", len(options) > 4 and options[4][:5] == (1000, 1887, "3", "Test Signet", "u111"),
              options[4] if len(options) > 4 else None)
        check("feitiço de teste (QA) e item que não existe fora", len(options) == 5, len(options))
        e1887, e8481 = D["enchants"][1887], D["enchants"][8481]
        check("efeito por feitiço passivo", tuple(e1887.values()) == ("Agility +7", "ITEM_MOD_AGILITY_SHORT=7"),
              tuple(e1887.values()))
        check("efeito direto com $k trocado", tuple(e8481.values()) ==
              ("Stamina +2 and Armor +16", "ITEM_MOD_STAMINA_SHORT=2,RESISTANCE0_NAME=16"), tuple(e8481.values()))
        check("receita e kit com nome e origem; pergaminho fora",
              D["enchantItems"][108] == "Formula: Enchant Boots - Test Agility" and items[109] == "v2~q"
              and D["enchantItems"][110] is None, (D["enchantItems"][108], items[109]))
        check("treinador entra nos NPCs", npcs[9] is not None and npcs[9][1] == "Enchant Trainer")
        check("efeito em ptBR", D["l10n"]["enchants"][1887] == "Agilidade +7")
        D_en = load_data(out, "enUS")
        check("sem traduções fora do ptBR", D_en["l10n"]["npcs"] is None)
        with open(os.path.join(out, "Items.lua"), encoding="utf-8") as fh:
            check("crédito do EG no cabeçalho", "licensed under CC BY 4.0" in fh.read())

    fails = [r for r in results if not r[1]]
    for name, ok, detail in results:
        if verbose or not ok:
            print("  %s %s%s" % ("ok " if ok else "FALHOU", name, (" -> %r" % (detail,)) if not ok and detail else ""))
    return len(fails), len(results) - len(fails)


def main(argv):
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    fails, passes = run("-v" in argv)
    print("== extrator\n  testes: %d | FALHAS: %d" % (passes + fails, fails))
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
