"""Gera a base embutida de origens (Data/*.lua) a partir de duas fontes:

  1. QuestieDB (addon instalado, modo "baked"): dados dentro do .toc como metadados
     "## X-<Entidade>-<id>-<campo>: <base64 CBOR>". Licença GPLv3 (ver LICENSE.md do QuestieDB).
  2. EG Link Forever (github.com/JIVESCORP/eg-link-output-wowf): JSON por versão do cliente,
     juntado aqui. Licença CC BY 4.0 (crédito obrigatório; avisar que os dados foram alterados).

Uso (da raiz do repositório):
    python tools\\extract_data.py --questie "E:\\World of Warcraft\\_forever_\\Interface\\AddOns\\QuestieDB" \\
                                  --eglink tools\\.cache\\eg-link-output-wowf

Regras de junção (decididas em 2026-12-01):
  - quests e recompensas: EG (como o servidor do Forever descreve) > Questie. Quest descrita
    pelo EG vale só com as recompensas que o EG lista;
  - drops, objetos e vendedores: união das duas; chance de drop do EG quando houver janelas
    de saque suficientes (MIN_WINDOWS);
  - chain: Questie (preQuestSingle / preQuestGroup) > ordem do servidor (nextQuestId do EG,
    nextQuestInChain do Questie);
  - crafting: receita -> item pelo nome ("Plans: X" -> X);
  - cada origem guarda de onde veio (~q só Questie, ~e só EG; sem marca = as duas), para o
    addon pular o que o Questie instalado já mostra ao vivo.
Correções dinâmicas do Questie (por facção/raça, em Lua) não são aplicadas.
"""

import argparse
import base64
import glob
import json
import math
import os
import re
import struct
import sys
import zlib
from collections import defaultdict

MAX_NPCS = 6        # acima disso o item vira "drop do mundo (N criaturas)"
MAX_LIST = 3        # objetos guardados por item
MAX_VENDORS = 8     # vendedores por item (o addon mostra os da facção do jogador)
MAX_CHAIN = 40      # passos seguidos para trás numa chain
MIN_WINDOWS = 10    # janelas de saque para mostrar a chance de drop
GEAR_CLASSES = (2, 4)
RECIPE_CLASS = 9
SYNTHETIC_AREA = 1000000   # + mapa: área própria das instâncias sem área no cliente nem no Questie
RECIPE_PREFIX = re.compile(r"^(?:Plans|Pattern|Schematic|Formula|Recipe|Manual|Design|Technique): (.+)$")

# Campos do QuestieDB (src/meta/*Meta.lua)
ITEM = dict(name=1, npcDrops=2, objectDrops=3, itemDrops=4, questRewards=6, itemLevel=9, cls=12, subClass=13,
            vendors=14)
NPC = dict(name=1, rank=6, zoneID=9, friendly=13)
QUEST = dict(name=1, startedBy=2, finishedBy=3, races=6, classes=7, objectives=10, preGroup=12, preSingle=13,
             exclusiveTo=16, nextInChain=22)
OBJECT = dict(name=1)


# ----------------------------------------------------------------------------
# CBOR (só o que os dados usam)
# ----------------------------------------------------------------------------

def _half(bits):
    sign = -1.0 if bits & 0x8000 else 1.0
    exp, frac = (bits >> 10) & 0x1F, bits & 0x3FF
    if exp == 0:
        return sign * frac * 2.0 ** -24
    if exp == 31:
        return sign * (math.inf if frac == 0 else math.nan)
    return sign * (1 + frac / 1024.0) * 2.0 ** (exp - 15)


def _cbor(b, i):
    ib = b[i]
    major, info = ib >> 5, ib & 31
    i += 1
    if major == 7:
        if info == 25:
            return _half(struct.unpack(">H", b[i:i + 2])[0]), i + 2
        if info == 26:
            return struct.unpack(">f", b[i:i + 4])[0], i + 4
        if info == 27:
            return struct.unpack(">d", b[i:i + 8])[0], i + 8
        return {20: False, 21: True, 22: None, 23: None}.get(info), i
    if info < 24:
        val = info
    elif info == 24:
        val, i = b[i], i + 1
    elif info == 25:
        val, i = struct.unpack(">H", b[i:i + 2])[0], i + 2
    elif info == 26:
        val, i = struct.unpack(">I", b[i:i + 4])[0], i + 4
    elif info == 27:
        val, i = struct.unpack(">Q", b[i:i + 8])[0], i + 8
    else:
        raise ValueError("CBOR de tamanho indefinido não suportado")
    if major == 0:
        return val, i
    if major == 1:
        return -1 - val, i
    if major in (2, 3):
        raw = bytes(b[i:i + val])
        return raw.decode("utf-8", "replace"), i + val
    if major == 4:
        out = []
        for _ in range(val):
            item, i = _cbor(b, i)
            out.append(item)
        return out, i
    if major == 5:
        out = {}
        for _ in range(val):
            key, i = _cbor(b, i)
            out[key], i = _cbor(b, i)
        return out, i
    if major == 6:
        return _cbor(b, i)
    raise ValueError("CBOR inválido")


def cbor_decode(data):
    return _cbor(data, 0)[0]


def as_row(value):
    """Linha escalar: mapa {índice: valor} ou lista (índice + 1)."""
    if isinstance(value, list):
        return {k + 1: v for k, v in enumerate(value)}
    return value if isinstance(value, dict) else {}


# ----------------------------------------------------------------------------
# QuestieDB
# ----------------------------------------------------------------------------

class QuestieDB:
    LINE = re.compile(r"^## (X-[^:]+): (.*)$")

    def __init__(self, folder):
        tocs = sorted(glob.glob(os.path.join(folder, "QuestieDB*.toc")))
        if not tocs:
            raise SystemExit("QuestieDB: nenhum .toc em %s" % folder)
        self.folder = folder
        self.meta = {}
        for toc in tocs:
            with open(toc, encoding="utf-8", errors="replace") as fh:
                for line in fh:
                    m = self.LINE.match(line.rstrip("\r\n"))
                    if m:
                        self.meta[m.group(1)] = m.group(2)
            if self.meta.get("X-Mode") == "baked":
                break
        if self.meta.get("X-Mode") != "baked":
            raise SystemExit("QuestieDB: modo 'baked' não encontrado")
        self.version = self._toc_field(tocs, "Version")
        self.commit = self.meta.get("X-BUILD-COMMIT", "")
        self._rows = {}
        self._ids = {}
        self._zones = None

    @staticmethod
    def _toc_field(tocs, name):
        for toc in tocs:
            with open(toc, encoding="utf-8", errors="replace") as fh:
                for line in fh:
                    if line.startswith("## %s:" % name):
                        return line.split(":", 1)[1].strip()
        return ""

    def stored(self, key):
        value = self.meta.get(key)
        if value is None:
            return None
        m = re.fullmatch(r"~(\d+)~", value)
        if m:
            parts = []
            for i in range(1, int(m.group(1)) + 1):
                part = self.meta.get("%s-%d" % (key, i))
                if part is None:
                    raise SystemExit("QuestieDB: pedaço %d de %s faltando" % (i, key))
                parts.append(part)
            value = "".join(parts)
        return value

    def _blob(self, key, compressed=False):
        value = self.stored(key)
        if value is None:
            return None
        raw = base64.b64decode(value)
        return cbor_decode(zlib.decompress(raw) if compressed else raw)

    def ids(self, entity):
        if entity not in self._ids:
            self._ids[entity] = self._blob("X-%s-IDS" % entity, compressed=True) or []
        return self._ids[entity]

    def field(self, entity, id_, index):
        key = (entity, id_)
        row = self._rows.get(key)
        if row is None:
            row = as_row(self._blob("X-%s-%d-S" % (entity, id_)))
            self._rows[key] = row
        if index in row:
            return row[index]
        return self._blob("X-%s-%d-%d" % (entity, id_, index))

    def exists(self, entity, id_):
        return ("X-%s-%d-S" % (entity, id_)) in self.meta

    def names(self, entity, locale):
        """Nomes traduzidos: {id: nome} (coluna 1 do bloco do idioma, alinhada aos IDs)."""
        block = self._blob("X-l10n-%s-%s" % (locale, entity), compressed=True)
        if block is None:
            return {}
        column = block[0] if isinstance(block, list) else block.get(1)
        if isinstance(column, dict):
            column = [column.get(i + 1) for i in range(max(column) if column else 0)]
        out = {}
        for id_, name in zip(self.ids(entity), column or []):
            if isinstance(name, str) and name:
                out[id_] = name
        return out

    # --- zonas (arquivos Lua de apoio) ---------------------------------------

    def zones(self):
        """(dungeons {área: nome}, apelidos {área alternativa: área principal}, instância -> área)."""
        if self._zones is not None:
            return self._zones
        consts = {}
        enum = os.path.join(self.folder, "src", "corrections", "enum", "zones.lua")
        if os.path.exists(enum):
            for name, value in re.findall(r"\b([A-Z0-9_]+)\s*=\s*(\d+)", open(enum, encoding="utf-8").read()):
                consts.setdefault(name, int(value))

        def value_of(text):
            text = text.strip()
            if text.isdigit():
                return int(text)
            m = re.match(r"ZoneDB\.zoneIDs\.([A-Z0-9_]+)", text)
            return consts.get(m.group(1)) if m else None

        dungeons, alias, instances = {}, {}, {}
        support = os.path.join(self.folder, "support")
        for path in glob.glob(os.path.join(support, "*", "Zones", "dungeons.lua")):
            for line in open(path, encoding="utf-8"):
                m = re.match(r'\s*\[([^\]]+)\]\s*=\s*\{"([^"]+)",\s*(nil|\{[^}]*\})', line)
                if not m:
                    continue
                area = value_of(m.group(1))
                if area is None:
                    continue
                dungeons[area] = m.group(2)
                if m.group(3) != "nil":
                    for alt in re.findall(r"[^{},\s]+", m.group(3)):
                        alt_id = value_of(alt)
                        if alt_id:
                            alias[alt_id] = area
        for path in glob.glob(os.path.join(support, "*", "Zones", "instanceIdToAreaId.lua")):
            for line in open(path, encoding="utf-8"):
                m = re.match(r"\s*\[(\d+)\]\s*=\s*([^,]+),", line)
                if m:
                    area = value_of(m.group(2))
                    if area:
                        instances[int(m.group(1))] = alias.get(area, area)
        self._zones = (dungeons, alias, instances)
        return self._zones


# ----------------------------------------------------------------------------
# EG Link Forever
# ----------------------------------------------------------------------------

def _build_key(path):
    return tuple(int(x) if x.isdigit() else 0 for x in os.path.basename(path).split("."))


class EGLink:
    def __init__(self, repo, product="wowf"):
        self.repo = repo
        builds = sorted(glob.glob(os.path.join(repo, "data", product, "*")), key=_build_key)
        if not builds:
            raise SystemExit("EG Link: nenhuma versão em %s" % os.path.join(repo, "data", product))
        self.builds = [os.path.basename(b) for b in builds]
        # Corpos de criatura: [npc] = {windows, deaths, empty, unknown}; drops[(item, npc)]
        self.corpse = defaultdict(lambda: dict(windows=0, deaths=0, empty=0, unknown=0))
        self.drops = defaultdict(int)
        self.item_npcs = defaultdict(set)
        self.item_objects = defaultdict(set)
        self.item_encounters = defaultdict(set)
        self.item_vendors = defaultdict(set)
        self.item_containers = defaultdict(set)   # item -> caixas (itens) que o continham ao abrir
        self.trainer_spells = defaultdict(set)    # feitiço -> treinadores que o ensinam
        self.trainer_rank = {}                    # feitiço -> nível da profissão exigido
        self.encounters = {}
        self.quests = {}
        self.turnin, self.starter = {}, {}
        self.npc_names, self.npc_class, self.npc_instance, self.npc_side = {}, {}, {}, {}
        self.npc_map = {}       # [npc] = mapa (instância) do combat log ou do encontro; versão mais nova vence
        self.object_names = {}
        self.item_names = {}    # itens que o servidor mandou (item_hotfixes): nomes dos itens do Forever
        for build in builds:
            self._loot(self._load(build, "loot.json"))
            self._vendors(self._load(build, "vendors.json"))
            self._npcs(self._load(build, "npcs.json"))
            self._trainers(self._load(build, "trainers.json"))
            data = self._load(build, "encounters.json")
            for eid, enc in (data or {}).get("encounters", {}).items():
                self.encounters[int(eid)] = enc
                for boss in enc.get("bosses") or []:
                    if enc.get("map") is not None:
                        self.npc_map[int(boss)] = enc["map"]
            # Mapa (instância) onde o combat log viu a criatura: o local dos NPCs que o Questie não tem
            data = self._load(build, "creatures.json")
            for nid, c in (data or {}).get("creatures", {}).items():
                for pos in ((c or {}).get("combatLog") or {}).get("positions") or []:
                    if isinstance(pos, dict) and pos.get("map") is not None:
                        self.npc_map[int(nid)] = pos["map"]
                        break
            data = self._load(build, "quests.enUS.json")
            for qid, quest in (data or {}).get("quests", {}).items():
                self.quests[int(qid)] = quest           # versão mais nova vence
            data = self._load(build, "creature_details.enUS.json")
            for nid, c in (data or {}).get("creatures", {}).items():
                if c.get("name"):
                    self.npc_names[int(nid)] = c["name"]
                if "classification" in c:
                    self.npc_class[int(nid)] = c["classification"]
            data = self._load(build, "item_hotfixes.enUS.json")
            for iid, item in (data or {}).get("items", {}).items():
                if item.get("status") == "valid" and item.get("name"):
                    self.item_names[int(iid)] = item["name"]
            data = self._load(build, "object_details.enUS.json")
            for oid, o in (data or {}).get("objects", {}).items():
                if o.get("name"):
                    self.object_names[int(oid)] = o["name"]

    @staticmethod
    def _load(build, name):
        path = os.path.join(build, name)
        if not os.path.exists(path):
            return None
        with open(path, encoding="utf-8") as fh:
            return json.load(fh)

    @staticmethod
    def _parse_key(key):
        parts = key.split("|")
        kind, _, ident = parts[0].partition(":")
        return kind, int(ident) if ident.isdigit() else None, parts[1:]

    def _loot(self, data):
        if not data:
            return
        for key, src in data.get("sources", {}).items():
            kind, ident, rest = self._parse_key(key)
            if ident is None:
                continue
            spell = any(p.startswith("spell:") for p in rest)
            if kind == "npc" and not spell:
                self.corpse[ident]["windows"] += src.get("windows", 0)
                for iid, info in src.get("items", {}).items():
                    iid = int(iid)
                    self.item_npcs[iid].add(ident)
                    self.drops[(iid, ident)] += info.get("drops", 0)
                for pos in src.get("positions", []) or []:
                    if isinstance(pos, dict) and pos.get("instance") is not None:
                        self.npc_instance.setdefault(ident, pos["instance"])
                        break
            elif kind == "object":
                for iid in src.get("items", {}):
                    self.item_objects[int(iid)].add(ident)
            elif kind == "item":
                for iid in src.get("items", {}):
                    self.item_containers[int(iid)].add(ident)
        for key, kill in data.get("kills", {}).items():
            kind, ident, rest = self._parse_key(key)
            # Em grupo, "empty" conta corpos de outros membros: fora da conta
            if kind != "npc" or ident is None or "group" in rest or any(p.startswith("spell:") for p in rest):
                continue
            for field in ("deaths", "empty", "unknown"):
                self.corpse[ident][field] += kill.get(field, 0)
        for key, roll in data.get("rolls", {}).items():
            kind, ident, _ = self._parse_key(key)
            if kind == "encounter" and ident is not None:
                for iid in roll.get("items", {}):
                    self.item_encounters[int(iid)].add(ident)

    def _vendors(self, data):
        for nid, vendor in (data or {}).get("vendors", {}).items():
            nid = int(nid)
            if vendor.get("name"):
                self.npc_names.setdefault(nid, vendor["name"])
            for entry in vendor.get("entries", {}).values():
                if entry.get("itemId"):
                    self.item_vendors[entry["itemId"]].add(nid)

    def _trainers(self, data):
        """Feitiço ensinado -> treinadores (encantamentos de treinador)."""
        for nid, trainer in (data or {}).get("trainers", {}).items():
            nid = int(nid)
            if trainer.get("name"):
                self.npc_names.setdefault(nid, trainer["name"])
            for spell, service in (trainer.get("services") or {}).items():
                if str(spell).isdigit():
                    self.trainer_spells[int(spell)].add(nid)
                    rank = (service or {}).get("skillRank")
                    if isinstance(rank, int) and rank > 0:
                        self.trainer_rank[int(spell)] = rank

    def _npcs(self, data):
        for nid, npc in (data or {}).get("npcs", {}).items():
            nid = int(nid)
            if npc.get("name"):
                self.npc_names.setdefault(nid, npc["name"])
            if npc.get("side") in ("Alliance", "Horde"):
                self.npc_side[nid] = npc["side"][0]
            for qid in npc.get("takes", {}) or {}:
                self.turnin.setdefault(int(qid), nid)
            for qid in npc.get("offers", {}) or {}:
                self.starter.setdefault(int(qid), nid)

    def chance(self, item, npc):
        """Chance de drop em % (None com poucas janelas de saque)."""
        c = self.corpse.get(npc)
        if not c or c["windows"] < MIN_WINDOWS:
            return None
        looked = c["deaths"] - c["unknown"]
        share = (looked - c["empty"]) / looked if looked >= MIN_WINDOWS else 1.0
        share = min(max(share, 0.0), 1.0)
        return 100.0 * share * self.drops.get((item, npc), 0) / c["windows"]

    def quest_rewards(self, qid):
        quest = self.quests.get(qid)
        if not quest:
            return None
        rewards = quest.get("rewards") or {}
        return {r["itemId"] for r in (rewards.get("items") or []) + (rewards.get("choices") or [])
                if r.get("itemId")}

    def boss_npcs(self, encounter):
        enc = self.encounters.get(encounter) or {}
        return [int(b) for b in enc.get("bosses", []) or []]


# ----------------------------------------------------------------------------
# Junção
# ----------------------------------------------------------------------------

def _plain(name):
    """Nome para comparar instâncias: minúsculo e sem o artigo inicial ("The Barrow Deeps" = "Barrow Deeps")."""
    name = (name or "").strip().lower()
    return name[4:] if name.startswith("the ") else name


def _tag(in_q, in_e):
    if in_q and in_e:
        return ""
    return "~q" if in_q else "~e"


def _ids(value):
    return [v for v in value if isinstance(v, int)] if isinstance(value, list) else []


def _prev_ids(prev):
    """IDs dos passos anteriores (ver Builder.prev): 0, um ID ou (tipo, [membros]); membro = ID ou
    tupla de alternativas."""
    if isinstance(prev, tuple):
        out = []
        for member in prev[1]:
            out.extend(member if isinstance(member, tuple) else [member])
        return out
    return [prev] if prev else []


def _prev_lua(prev):
    """Campo 5 de Data/Quests.lua: número, {a,b} (todas), {a,b,any=true} (uma delas); no grupo, um
    membro com alternativas (exclusiveTo) vira {a,x} dentro dele: {{a,x},b}."""
    if isinstance(prev, tuple):
        parts = [("{%s}" % ",".join(str(i) for i in m)) if isinstance(m, tuple) else str(m) for m in prev[1]]
        return "{%s%s}" % (",".join(parts), ",any=true" if prev[0] == "any" else "")
    return "%d" % (prev or 0)


def _race_mask(hexmask):
    """raceMask do EG (16 dígitos hex) -> máscara de raças do Questie (0 = todas)."""
    try:
        mask = int(hexmask, 16)
    except (TypeError, ValueError):
        return 0
    low = mask & 0xFF
    return 0 if low in (0, 0xFF) else low


class Builder:
    def __init__(self, qdb, eg, wago=None):
        self.wago = wago
        self._client_classes = None   # [itemID] = (classe, subclasse) da tabela Item do cliente
        self._zones = None
        self.enchants, self.enchant_options, self.enchant_items = {}, [], {}
        self.qdb, self.eg = qdb, eg
        self.items = {}       # id -> [tokens]
        self.recipes = {}     # id -> (profissão, nome)
        self.containers = {}  # id -> nome: caixas que entregam equipamento ao abrir (ex.: Tier 0.5)
        self.npc_ids, self.object_ids, self.quest_ids = set(), set(), set()
        self.sole_drops = defaultdict(int)   # [npc] = equipáveis que só ele derruba
        self.boss_npcs = set()
        for enc in eg.encounters.values():
            self.boss_npcs.update(int(b) for b in enc.get("bosses", []) or [])

    # --- itens -----------------------------------------------------------------

    def q_item(self, iid, key):
        if not self.qdb.exists("Item", iid):
            return None
        return self.qdb.field("Item", iid, ITEM[key])

    def item_class(self, iid):
        """(classe, subclasse) do Questie; se ele não tiver a classe (itens novos do Forever), a da tabela
        Item do cliente (wago)."""
        cls = self.qdb.field("Item", iid, ITEM["cls"])
        if cls is not None:
            return cls, self.qdb.field("Item", iid, ITEM["subClass"])
        if self._client_classes is None:
            self._client_classes = {}
            if self.wago is not None:
                for r in self.wago.rows("Item"):
                    try:
                        self._client_classes[int(r["ID"])] = (int(r["ClassID"]), int(r["SubclassID"]))
                    except (KeyError, TypeError, ValueError):
                        pass
        return self._client_classes.get(iid, (None, None))

    def sources(self, iid):
        tokens = []
        eg = self.eg
        q_npcs = set(_ids(self.q_item(iid, "npcDrops")))
        e_npcs = set(eg.item_npcs.get(iid, ()))
        for enc in eg.item_encounters.get(iid, ()):
            e_npcs.update(eg.boss_npcs(enc))
        npcs = q_npcs | e_npcs
        if len(npcs) == 1 and iid not in self.recipes and iid not in self.containers \
                and iid not in self.enchant_items:
            self.sole_drops[next(iter(npcs))] += 1
        if len(npcs) > MAX_NPCS:
            tokens.append("w%d%s" % (len(npcs), _tag(bool(q_npcs), bool(e_npcs))))
        else:
            for npc in sorted(npcs):
                chance = eg.chance(iid, npc)
                text = "d%d" % npc
                if chance is not None and chance > 0:
                    text += ":%s" % _pct(chance)
                tokens.append(text + _tag(npc in q_npcs, npc in e_npcs))
                self.npc_ids.add(npc)
        for kind, q_set, e_set in (
                ("o", set(_ids(self.q_item(iid, "objectDrops"))), set(eg.item_objects.get(iid, ()))),
                ("v", set(_ids(self.q_item(iid, "vendors"))), set(eg.item_vendors.get(iid, ())))):
            both = sorted(q_set & e_set) + sorted((q_set | e_set) - (q_set & e_set))
            for ident in both[:MAX_LIST if kind == "o" else MAX_VENDORS]:
                tokens.append("%s%d%s" % (kind, ident, _tag(ident in q_set, ident in e_set)))
                (self.object_ids if kind == "o" else self.npc_ids).add(ident)
        q_quests = set(_ids(self.q_item(iid, "questRewards")))
        e_quests = self._eg_item_quests.get(iid, set())
        for qid in sorted(q_quests | e_quests):
            described = eg.quest_rewards(qid)
            if described is not None and iid not in described:
                continue      # o servidor descreve a quest e o item não está nas recompensas
            tokens.append("q%d%s" % (qid, _tag(qid in q_quests, described is not None)))
            self.quest_ids.add(qid)
        return tokens

    def build(self):
        eg, qdb = self.eg, self.qdb
        self._eg_item_quests = defaultdict(set)
        for qid in eg.quests:
            for iid in eg.quest_rewards(qid) or ():
                self._eg_item_quests[iid].add(qid)
        self._eg_reward_items = set(self._eg_item_quests)
        gear, by_name, recipes = set(), defaultdict(list), []
        for iid in qdb.ids("Item"):
            cls = self.item_class(iid)[0]
            if cls in GEAR_CLASSES:
                gear.add(iid)
                name = qdb.field("Item", iid, ITEM["name"])
                if isinstance(name, str):
                    by_name[name].append(iid)
            elif cls == RECIPE_CLASS:
                recipes.append(iid)
        # Pesquisa pelo nome: todos os equipáveis do Questie (nome e nível) + os nomes que só o EG tem
        # (itens do Forever; o addon filtra o que não é equipamento pelo tipo, que o jogo dá sem cache)
        self.search_names, self.search_levels = {}, {}
        for iid in gear:
            name = qdb.field("Item", iid, ITEM["name"])
            if isinstance(name, str) and name:
                self.search_names[iid] = name
                level = qdb.field("Item", iid, ITEM["itemLevel"])
                if isinstance(level, int) and level > 0:
                    self.search_levels[iid] = level
        known = set(qdb.ids("Item"))
        # Equipamentos (Questie) + itens que só o EG conhece: os que uma quest pode pedir como original
        self.gear_ids = set(gear) | {i for i in eg.item_names if i not in known}
        for iid, name in eg.item_names.items():
            if iid not in known:
                self.search_names[iid] = name
        # Itens que o Questie não conhece: entram se o EG souber a origem (o jogo filtra o que não é equipamento)
        for table in (eg.item_npcs, eg.item_objects, eg.item_encounters, eg.item_vendors):
            gear.update(i for i in table if i not in known)
        gear.update(i for i in self._eg_reward_items if i not in known)
        crafted = defaultdict(list)
        for rid in recipes:
            m = RECIPE_PREFIX.match(qdb.field("Item", rid, ITEM["name"]) or "")
            if m and m.group(1) in by_name:
                for iid in by_name[m.group(1)]:
                    crafted[iid].append(rid)
                self.recipes[rid] = (self.item_class(rid)[1] or 0,
                                     qdb.field("Item", rid, ITEM["name"]))
        # Caixas: o equipamento vem dentro de um item que se abre (Questie itemDrops + caixas abertas no EG)
        boxed = {}
        for iid in gear:
            boxes = set(_ids(self.q_item(iid, "itemDrops"))) | set(eg.item_containers.get(iid, ()))
            if boxes:
                boxed[iid] = boxes
                for box in boxes:
                    name = qdb.field("Item", box, ITEM["name"]) if qdb.exists("Item", box) else eg.item_names.get(box)
                    self.containers[box] = name or ""
        for iid in sorted(gear):
            tokens = self.sources(iid) + ["r%d" % rid for rid in sorted(crafted.get(iid, ()))] \
                + ["c%d" % box for box in sorted(boxed.get(iid, ()))]
            if tokens:
                self.items[iid] = tokens
        for rid in sorted(self.recipes) + sorted(self.containers):
            tokens = self.sources(rid)
            if tokens:
                self.items[rid] = tokens
        self._enchants()
        self._quests()
        return self

    def _item_exists(self, iid):
        """O item existe no Forever: o QuestieDB o conhece ou o EG sabe de onde vem."""
        return self.qdb.exists("Item", iid) or bool(self.sources(iid))

    def _enchants(self):
        """Encantamentos (tools/enchants.py): receitas e itens que aplicam ganham as próprias origens."""
        if not self.wago:
            return
        import enchants

        def item_name(iid):
            name = self.qdb.field("Item", iid, ITEM["name"]) if self.qdb.exists("Item", iid) else None
            return name or self.eg.item_names.get(iid)

        self.enchants, self.enchant_options, self.enchant_items = enchants.build(
            self.wago, self.eg, item_name, item_known=self._item_exists)
        for iid in sorted(self.enchant_items):
            tokens = self.sources(iid)
            if tokens:
                self.items[iid] = tokens
        for option in self.enchant_options:
            sources = option[4]
            for source in sources:
                if source[0] == "t":
                    self.npc_ids.add(int(source[1:]))
                elif source[0] == "q":
                    self.quest_ids.add(int(source[1:]))

    # --- quests e chains -------------------------------------------------------

    def _prev_maps(self):
        """Quem aponta cada quest como próxima (nextQuestInChain do Questie / nextQuestId do EG): listas."""
        prev_q, prev_e = {}, {}
        for qid in self.qdb.ids("Quest"):
            nxt = self.qdb.field("Quest", qid, QUEST["nextInChain"])
            if isinstance(nxt, int) and nxt > 0:
                prev_q.setdefault(nxt, []).append(qid)
        for qid, quest in self.eg.quests.items():
            nxt = quest.get("nextQuestId")
            if isinstance(nxt, int) and nxt > 0:
                prev_e.setdefault(nxt, []).append(qid)
        return prev_q, prev_e

    def prev(self, qid, prev_q, prev_e):
        """Passos anteriores: 0 (nenhum), um ID, ("all", [membros]) = preQuestGroup (todas) ou
        ("any", [IDs]) = uma delas basta (preQuestSingle com várias, ou várias quests que apontam esta
        como a próxima). Como no Questie (IsPreQuestGroupFulfilled): ID negativo no grupo = aquela quest,
        obrigatória; membro com exclusiveTo vale feito por qualquer das exclusivas -> o membro vira a
        tupla (ID, exclusivas...), "uma delas"."""
        if self.qdb.exists("Quest", qid):
            group = list(dict.fromkeys(_ids(self.qdb.field("Quest", qid, QUEST["preGroup"]))))
            if group:
                members = []
                for p in group:
                    pid = abs(p)
                    alts = [x for x in _ids(self.qdb.field("Quest", pid, QUEST["exclusiveTo"]))
                            if x > 0 and x != pid] if p > 0 and self.qdb.exists("Quest", pid) else []
                    members.append(tuple([pid] + alts) if alts else pid)
                members = list(dict.fromkeys(members))
                if len(members) == 1 and isinstance(members[0], int):
                    return members[0]
                return ("all", members)
            single = list(dict.fromkeys(abs(p) for p in _ids(self.qdb.field("Quest", qid, QUEST["preSingle"]))))
            if len(single) == 1:
                return single[0]
            if single:
                return ("any", single)
        for found in (prev_q.get(qid), prev_e.get(qid)):
            if found:
                ids = list(dict.fromkeys(found))
                return ids[0] if len(ids) == 1 else ("any", ids)
        return 0

    def required_gear(self, qid, in_q, eg_quest):
        """Equipamentos que a quest pede (objetivos de item do Questie e do EG): a versão original de um
        item melhorado pela quest (ex.: peça de Tier 0 -> Tier 0.5). O addon liga pelo espaço do corpo."""
        ids = set()
        if in_q:
            objectives = self.qdb.field("Quest", qid, QUEST["objectives"])
            items = objectives[2] if isinstance(objectives, list) and len(objectives) > 2 else                 (objectives.get(3) if isinstance(objectives, dict) else None)
            for item in items or []:
                if isinstance(item, list) and item and isinstance(item[0], int):
                    ids.add(item[0])
        for objective in eg_quest.get("objectives") or []:
            if objective.get("type") == "item" and isinstance(objective.get("objectId"), int):
                ids.add(objective["objectId"])
        return tuple(sorted(i for i in ids if i in self.gear_ids))

    def _quests(self):
        prev_q, prev_e = self._prev_maps()
        self.quest_rows = {}
        pending = sorted(self.quest_ids)
        while pending:
            qid = pending.pop()
            if qid in self.quest_rows:
                continue
            in_q = self.qdb.exists("Quest", qid)
            eg_quest = self.eg.quests.get(qid) or {}
            name = eg_quest.get("title") or (self.qdb.field("Quest", qid, QUEST["name"]) if in_q else None) \
                or ""
            turnin, starter = 0, 0
            if in_q:
                finished = self.qdb.field("Quest", qid, QUEST["finishedBy"])
                if isinstance(finished, list) and finished and _ids(finished[0]):
                    turnin = _ids(finished[0])[0]
                started = self.qdb.field("Quest", qid, QUEST["startedBy"])
                if isinstance(started, list) and started and _ids(started[0]):
                    starter = _ids(started[0])[0]
            turnin = turnin or self.eg.turnin.get(qid, 0)
            starter = starter or self.eg.starter.get(qid, 0)
            races = (self.qdb.field("Quest", qid, QUEST["races"]) if in_q else None)
            if not isinstance(races, int):
                races = _race_mask(eg_quest.get("raceMask"))
            classes = self.qdb.field("Quest", qid, QUEST["classes"]) if in_q else 0
            prev = self.prev(qid, prev_q, prev_e)
            self.quest_rows[qid] = (name, turnin, races or 0, classes if isinstance(classes, int) else 0, prev,
                                    starter, self.required_gear(qid, in_q, eg_quest))
            self.npc_ids.update(n for n in (turnin, starter) if n)
            for p in _prev_ids(prev):
                if p not in self.quest_rows and len(self.quest_rows) < 50000:
                    pending.append(p)
        # Corta ciclos de chain (a quest não pode ser o próprio ancestral, por nenhum dos ramos)
        for qid in list(self.quest_rows):
            seen, stack, depth = set(), list(_prev_ids(self.quest_rows[qid][4])), 0
            while stack and depth < MAX_CHAIN * 8:
                cur = stack.pop()
                depth += 1
                if cur == qid:
                    row = self.quest_rows[qid]
                    self.quest_rows[qid] = row[:4] + (0,) + row[5:]
                    break
                if cur in seen or cur not in self.quest_rows:
                    continue
                seen.add(cur)
                stack.extend(_prev_ids(self.quest_rows[cur][4]))

    # --- tabelas de apoio ------------------------------------------------------

    def zones(self):
        """As zonas do Questie mais as instâncias que só o EG viu (dungeons e raids novas do Forever):
        a área vem da tabela Map do cliente, de uma dungeon com o mesmo nome ou, sem nenhuma das duas,
        de um ID próprio (SYNTHETIC_AREA + mapa), que só a base conhece."""
        if self._zones is not None:
            return self._zones
        dungeons, alias, instances = (dict(t) for t in self.qdb.zones())
        maps = {}
        if self.wago is not None:
            for r in self.wago.rows("Map"):
                try:
                    if int(r["InstanceType"]) in (1, 2):
                        maps[int(r["ID"])] = (int(r["AreaTableID"] or 0), r["MapName_lang"])
                except (KeyError, TypeError, ValueError):
                    pass
        by_name = {_plain(name): area for area, name in dungeons.items()}
        for map_id in sorted(set(self.eg.npc_map.values()) | set(self.eg.npc_instance.values())):
            if map_id in instances or map_id not in maps:
                continue
            area, name = maps[map_id]
            if area <= 0:
                area = by_name.get(_plain(name)) or SYNTHETIC_AREA + map_id
            area = alias.get(area, area)
            if area not in dungeons and name:
                dungeons[area] = name
                by_name[_plain(name)] = area
            instances[map_id] = area
        self._zones = (dungeons, alias, instances)
        return self._zones

    def npc_rows(self):
        dungeons, alias, instances = self.zones()
        rows = {}
        for nid in sorted(self.npc_ids):
            in_q = self.qdb.exists("Npc", nid)
            name = (self.qdb.field("Npc", nid, NPC["name"]) if in_q else None) or self.eg.npc_names.get(nid)
            if not name:
                continue
            zone = self.qdb.field("Npc", nid, NPC["zoneID"]) if in_q else 0
            if not isinstance(zone, int) or zone <= 0:
                zone = instances.get(self.eg.npc_instance.get(nid)) or instances.get(self.eg.npc_map.get(nid), 0)
            zone = alias.get(zone, zone)
            rank = self.qdb.field("Npc", nid, NPC["rank"]) if in_q else None
            # Boss de dungeon costuma ter rank 1 (elite) como o trash: na dungeon, quem sozinho
            # derruba 2+ equipáveis é boss (o trash divide o drop entre vários mobs)
            boss = rank == 3 or self.eg.npc_class.get(nid) == 3 or nid in self.boss_npcs \
                or (zone in dungeons and self.sole_drops.get(nid, 0) >= 2)
            # Facção amiga: "A" ou "H" (só de uma); "" = das duas ou hostil (não filtra)
            friendly = self.qdb.field("Npc", nid, NPC["friendly"]) if in_q else None
            if friendly not in ("A", "H"):
                friendly = self.eg.npc_side.get(nid, "") if not in_q else ""
            rows[nid] = (name, zone or 0, 1 if boss else 0, friendly)
        return rows

    def object_rows(self):
        rows = {}
        for oid in sorted(self.object_ids):
            name = (self.qdb.field("Object", oid, OBJECT["name"]) if self.qdb.exists("Object", oid) else None) \
                or self.eg.object_names.get(oid)
            if name:
                rows[oid] = name
        return rows


def _pct(value):
    if value >= 10:
        return "%d" % round(value)
    text = "%.1f" % max(value, 0.1)
    return text[:-2] if text.endswith(".0") else text


# ----------------------------------------------------------------------------
# Saída Lua
# ----------------------------------------------------------------------------

def lua_str(text):
    out = ['"']
    for ch in text:
        if ch in '"\\':
            out.append("\\" + ch)
        elif ch == "\n":
            out.append("\\n")
        elif ord(ch) < 32:
            out.append("\\%d" % ord(ch))
        else:
            out.append(ch)
    out.append('"')
    return "".join(out)


HEADER = """-- ============================================================
--  {file} (GERADO por tools/extract_data.py; não editar à mão)
--  {what}
--  Fontes: QuestieDB {qversion} ({qcommit}), GPLv3;
--  EG Link Forever ({egbuilds}), CC BY 4.0: Data from Efficient Games
--  (https://efficient.games), licensed under CC BY 4.0. Dados alterados:
--  selecionados, juntados entre versões e resumidos.
-- ============================================================

local _, ns = ...
local D = ns.GearData
"""


def write(path, text):
    with open(path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)


def emit(out_dir, builder, qdb, eg):
    os.makedirs(out_dir, exist_ok=True)
    head = dict(qversion=qdb.version or "?", qcommit=(qdb.commit or "?")[:12],
                egbuilds="%s..%s" % (eg.builds[0], eg.builds[-1]))
    npcs, objects = builder.npc_rows(), builder.object_rows()
    dungeons, alias, _ = builder.zones()
    files = []

    def put(name, what, body, prefix=""):
        text = HEADER.format(file="Data/" + name, what=what, **head) + prefix + body
        write(os.path.join(out_dir, name), text)
        files.append(name)

    meta = ("ns.GearData = {{\n    version = {v},\n    questie = {q},\n    eglink = {e},\n"
            "    items = {{}}, npcs = {{}}, quests = {{}}, objects = {{}}, recipes = {{}}, zones = {{}},\n"
            "    containers = {{}}, names = {{}}, levels = {{}}, enchants = {{}}, enchantOptions = {{}},\n"
            "    enchantItems = {{}}, l10n = {{}},\n}}\n").format(
        v=lua_str("%s / %s" % (qdb.version or "?", eg.builds[-1])), q=lua_str(qdb.version or "?"),
        e=lua_str(eg.builds[-1]))
    text = HEADER.format(file="Data/Data.lua", what="Cabeçalho da base embutida (versões das fontes).", **head)
    write(os.path.join(out_dir, "Data.lua"), text.replace("local D = ns.GearData\n", "") + meta)
    files.append("Data.lua")

    lines = ["D.items = {"]
    for iid in sorted(builder.items):
        lines.append("[%d]=%s," % (iid, lua_str(",".join(builder.items[iid]))))
    lines.append("}\n")
    put("Items.lua", "[itemID] = \"origens\": d<npc>[:chance%] drop, w<n> drop do mundo, o<objeto>,\n"
        "--  v<npc> vendedor, q<quest>, r<receita>; ~q só Questie, ~e só EG.", "\n".join(lines))

    lines = ["D.npcs = {"]
    for nid in sorted(npcs):
        name, zone, boss, friendly = npcs[nid]
        lines.append("[%d]={%s,%d,%d,%s}," % (nid, lua_str(name), zone, boss, lua_str(friendly)))
    lines.append("}\n")
    put("Npcs.lua", "[npcID] = { nome, área (ID de AreaTable; 0 = ?), 1 se boss, facção amiga (A/H/\"\") }", "\n".join(lines))

    lines = ["D.quests = {"]
    for qid in sorted(builder.quest_rows):
        name, turnin, races, classes, prev, starter, required = builder.quest_rows[qid]
        extra = ",%s" % lua_str(",".join(str(i) for i in required)) if required else ""
        lines.append("[%d]={%s,%d,%d,%d,%s,%d%s}," % (qid, lua_str(name), turnin, races, classes, _prev_lua(prev),
                                                      starter, extra))
    lines.append("}\n")
    put("Quests.lua", "[questID] = { nome, NPC que recebe, raças (máscara), classes (máscara), passo anterior,\n"
        "--  NPC que inicia[, \"equipamentos que a quest pede\"] }\n"
        "--  Passo anterior: número (0 = nenhum), {a,b} = todas antes, {a,b,any=true} = uma delas basta;\n"
        "--  no grupo, {{a,x},b} = a (ou a exclusiva x) e b.",
        "\n".join(lines))

    lines = ["D.objects = {"]
    for oid in sorted(objects):
        lines.append("[%d]=%s," % (oid, lua_str(objects[oid])))
    lines.append("}\n")
    lines.append("D.recipes = {")
    for rid in sorted(builder.recipes):
        sub, name = builder.recipes[rid]
        lines.append("[%d]={%d,%s}," % (rid, sub, lua_str(name or "")))
    lines.append("}\n")
    lines.append("D.containers = {")
    for cid in sorted(builder.containers):
        lines.append("[%d]=%s," % (cid, lua_str(builder.containers[cid])))
    lines.append("}\n")
    # Só as dungeons: o nome das zonas abertas vem do cliente (C_Map.GetAreaInfo)
    lines.append("D.zones = {")
    for area in sorted(dungeons):
        lines.append("[%d]=%s," % (area, lua_str(dungeons[area])))
    lines.append("}\n")
    put("Places.lua", "Objetos, receitas ({ subclasse = profissão, nome }), caixas ([item] = nome) e dungeons\n"
        "--  ([área] = nome).",
        "\n".join(lines))

    lines = ["D.names = {"]
    for iid in sorted(builder.search_names):
        lines.append("[%d]=%s," % (iid, lua_str(builder.search_names[iid])))
    lines.append("}\n")
    lines.append("D.levels = {")
    for iid in sorted(builder.search_levels):
        lines.append("[%d]=%d," % (iid, builder.search_levels[iid]))
    lines.append("}\n")
    put("Names.lua", "Pesquisa pelo nome: [itemID] = nome em inglês (equipáveis do Questie + itens que só o EG\n"
        "--  conhece) e [itemID] = nível do item.", "\n".join(lines))

    lines = ["D.enchants = {"]
    for eid in sorted(builder.enchants):
        text, _, stats = builder.enchants[eid]
        packed = ",".join("%s=%d" % (key, stats[key]) for key in sorted(stats))
        lines.append("[%d]={%s,%s}," % (eid, lua_str(text), lua_str(packed)))
    lines.append("}\n")
    lines.append("D.enchantOptions = {")
    for spell, eid, slots, label, sources, cls, inv, sub in builder.enchant_options:
        lines.append("{%d,%d,%s,%s,%s,%d,%d,%d}," % (spell, eid, lua_str(",".join(str(s) for s in slots)),
                                                       lua_str(label), lua_str(",".join(sources)), cls, inv, sub))
    lines.append("}\n")
    lines.append("D.enchantItems = {")
    for iid in sorted(builder.enchant_items):
        lines.append("[%d]=%s," % (iid, lua_str(builder.enchant_items[iid])))
    lines.append("}\n")
    put("Enchants.lua", "Encantamentos (tabelas do cliente do Forever via wago.tools): [encantamento] = { efeito,\n"
        "--  \"CHAVE=valor,...\" }; opções = { feitiço, encantamento, \"espaços\", nome, \"origens\", classe do item,\n"
        "--  máscara de inventário, máscara de subclasse } (origens: p<profissão>[:<nível>], t<treinador>,\n"
        "--  f<receita>, u<item que aplica>, q<quest>); itens = nome.",
        "\n".join(lines))

    ptbr = dict(npcs=qdb.names("Npc", "ptBR"), quests=qdb.names("Quest", "ptBR"),
                objects=qdb.names("Object", "ptBR"), items=qdb.names("Item", "ptBR"))
    lines = ["D.l10n = {"]
    ptbr["containers"] = ptbr["enchantItems"] = ptbr["items"]
    ptbr["enchants"] = {eid: e[1] for eid, e in builder.enchants.items() if e[1]}
    for key, ids in (("npcs", npcs), ("quests", builder.quest_rows), ("objects", objects),
                     ("items", builder.search_names), ("containers", builder.containers),
                     ("enchants", builder.enchants), ("enchantItems", builder.enchant_items)):
        lines.append("%s = {" % key)
        for i in sorted(ids):
            name = ptbr[key].get(i)
            if name:
                lines.append("[%d]=%s," % (i, lua_str(name)))
        lines.append("},")
    lines.append("}\n")
    put("L10n_ptBR.lua", "Nomes em português (QuestieDB; efeito dos encantamentos do wago.tools): NPCs, quests,\n"
        "--  objetos, itens (pesquisa), caixas, encantamentos e itens de encantamento. Só no cliente ptBR.",
        "\n".join(lines), prefix="if GetLocale() ~= \"ptBR\" then return end\n\n")
    return files, npcs, objects


def main(argv=None):
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    here = os.path.dirname(os.path.abspath(__file__))
    parser = argparse.ArgumentParser(description="Gera Data/*.lua do Gear Planner")
    parser.add_argument("--questie", default=os.environ.get(
        "GEARPLANNER_QUESTIEDB", r"E:\World of Warcraft\_forever_\Interface\AddOns\QuestieDB"))
    parser.add_argument("--eglink", default=os.path.join(here, ".cache", "eg-link-output-wowf"))
    parser.add_argument("--out", default=os.path.join(os.path.dirname(here), "Data"))
    parser.add_argument("--wago", default=os.path.join(here, ".cache", "wago"),
                        help="cache das tabelas do cliente (wago.tools); baixa o que faltar")
    parser.add_argument("--wago-build", default=None, help="versão do cliente (padrão: a do EG Link mais novo)")
    parser.add_argument("--offline", action="store_true", help="não baixa tabelas (usa só o cache)")
    args = parser.parse_args(argv)
    qdb = QuestieDB(args.questie)
    eg = EGLink(args.eglink)
    sys.path.insert(0, here)
    import enchants
    wago = enchants.Wago(args.wago, args.wago_build or eg.builds[-1], download=not args.offline)
    builder = Builder(qdb, eg, wago).build()
    files, npcs, objects = emit(args.out, builder, qdb, eg)
    counts = defaultdict(int)
    for tokens in builder.items.values():
        for t in tokens:
            counts[t[0]] += 1
    total = sum(os.path.getsize(os.path.join(args.out, f)) for f in files)
    print("QuestieDB %s | EG Link %d versões (%s..%s)" % (qdb.version, len(eg.builds), eg.builds[0], eg.builds[-1]))
    print("itens: %d (receitas: %d) | npcs: %d | quests: %d | objetos: %d | nomes para pesquisa: %d" % (
        len(builder.items), len(builder.recipes), len(npcs), len(builder.quest_rows), len(objects),
        len(builder.search_names)))
    print("origens: drop %d, drop do mundo %d, objeto %d, vendedor %d, quest %d, receita %d" % (
        counts["d"], counts["w"], counts["o"], counts["v"], counts["q"], counts["r"]))
    per_slot = defaultdict(int)
    for option in builder.enchant_options:
        slots = option[2]
        for slot in slots:
            per_slot[slot] += 1
    print("encantamentos: %d efeitos, %d opções, %d itens (receitas/aplicam) | por espaço: %s" % (
        len(builder.enchants), len(builder.enchant_options), len(builder.enchant_items),
        ", ".join("%d=%d" % (s, per_slot[s]) for s in sorted(per_slot))))
    print("arquivos: %s | %.0f KB" % (", ".join(files), total / 1024.0))
    return 0


if __name__ == "__main__":
    sys.exit(main())
