"""Encantamentos para o planejador, das tabelas do cliente do Forever (DB2) publicadas pelo wago.tools.

Usado por extract_data.py. As tabelas ficam em cache em tools/.cache/wago/<versão>/<Tabela>[.<idioma>].csv
e só são baixadas se faltarem (a versão é a mesma do EG Link mais novo: o build do cliente do Forever).

O que sai (ver extract_data.emit):
  enchants[enchantID] = (texto enUS, texto ptBR, atributos {chave ITEM_MOD_*: valor})
  options = [(spellID, enchantID, [espaços], rótulo enUS, [origens], classe, máscara de inventário,
              máscara de subclasse)]   (as três últimas: o addon confere com o item planejado)
      origens: "p<profissão>[:<nível>]", "t<npc treinador>", "f<item receita>", "u<item que aplica>",
               "q<quest que dá o encantamento>"
  items[itemID] = nome enUS   (receitas e itens que aplicam: aparecem como origem)

Regras:
  - feitiço que encanta = efeito 53 (ENCHANT_ITEM), número do encantamento em EffectMiscValue_0;
  - espaços pelo SpellEquippedItems (classe 4, máscara de tipos de inventário), só os 9 do planejador;
  - fora: feitiços de teste ("QA..."); pergaminho (item que aplica) de um feitiço de profissão
    (repete a receita);
  - receita = item com o feitiço no gatilho 6 (aprender); item que aplica = gatilho 0 (usar);
  - atributos: efeito 4 (resistência; escola 0 = armadura), 5 (atributo de item) ou 3 (feitiço passivo:
    auras de atributo, resistência, dano/cura mágicos, poder de ataque, Defesa, regeneração...).
"""

import csv
import os
import re
import urllib.request
from collections import defaultdict

TABLES = ["SpellEffect", "SpellEquippedItems", "SpellName", "SpellItemEnchantment", "SkillLineAbility",
          "ItemEffect", "ItemXItemEffect", "Item"]
URL = "https://wago.tools/db2/%s/csv?build=%s%s"
USER_AGENT = "GearPlanner-extractor"

# Tipo de inventário (bit da máscara) -> espaço do planejador (14 escudo e 23 item de mão secundária -> 17).
# Sem cintura (6): pedido do usuário (os "Tinker" de Engenharia ficam de fora).
INV_TO_SLOT = {1: 1, 2: 2, 3: 3, 16: 15, 5: 5, 20: 5, 9: 9, 10: 10, 7: 7, 8: 8, 14: 17, 23: 17}
MAIN_HAND, OFF_HAND, RANGED = 16, 17, 18
# Subclasses de arma (classe 2): corpo a corpo de uma mão, de duas mãos e de longo alcance
WEAPON_ONE_HAND = {0, 4, 7, 13, 15}          # machado, maça, espada, punho, adaga
WEAPON_TWO_HAND = {1, 5, 6, 8, 10, 17}       # machado, maça, haste, espada, cajado, lança
WEAPON_RANGED = {2, 3, 18}                   # arco, arma de fogo, besta (miras)
ARMOR_SHIELD = 6                             # subclasse escudo (classe 4)


def _slots(cls, inv, sub):
    """Espaços do planejador onde o encantamento cabe (classe, máscara de inventário, máscara de subclasse)."""
    bits = {b for b in range(32) if sub & (1 << b)}
    if cls == 2:
        slots = set()
        if bits & (WEAPON_ONE_HAND | WEAPON_TWO_HAND):
            slots.add(MAIN_HAND)
        if bits & WEAPON_ONE_HAND:
            slots.add(OFF_HAND)
        if bits & WEAPON_RANGED:
            slots.add(RANGED)
        return sorted(slots)
    if cls == 4:
        slots = {slot for b, slot in INV_TO_SLOT.items() if inv & (1 << b)}
        if not inv and ARMOR_SHIELD in bits:
            slots.add(OFF_HAND)
        return sorted(slots)
    return []

ENCHANT_ITEM = 53
TRIGGER_USE, TRIGGER_LEARN = 0, 6

# Atributo de item (efeito 5 do encantamento) -> chave do painel de atributos
ITEM_MOD = {0: "ITEM_MOD_MANA_SHORT", 1: "ITEM_MOD_HEALTH_SHORT", 3: "ITEM_MOD_AGILITY_SHORT",
            4: "ITEM_MOD_STRENGTH_SHORT", 5: "ITEM_MOD_INTELLECT_SHORT", 6: "ITEM_MOD_SPIRIT_SHORT",
            7: "ITEM_MOD_STAMINA_SHORT", 12: "ITEM_MOD_DEFENSE_SKILL_RATING_SHORT",
            13: "ITEM_MOD_DODGE_RATING_SHORT", 14: "ITEM_MOD_PARRY_RATING_SHORT", 15: "ITEM_MOD_BLOCK_RATING_SHORT",
            31: "ITEM_MOD_HIT_RATING_SHORT", 32: "ITEM_MOD_CRIT_RATING_SHORT", 38: "ITEM_MOD_ATTACK_POWER_SHORT",
            39: "ITEM_MOD_RANGED_ATTACK_POWER_SHORT", 41: "ITEM_MOD_SPELL_HEALING_DONE_SHORT",
            42: "ITEM_MOD_SPELL_DAMAGE_DONE_SHORT", 43: "ITEM_MOD_MANA_REGENERATION_SHORT",
            45: "ITEM_MOD_SPELL_POWER_SHORT", 46: "ITEM_MOD_HEALTH_REGEN_SHORT", 48: "ITEM_MOD_BLOCK_VALUE_SHORT"}
STAT = {0: "ITEM_MOD_STRENGTH_SHORT", 1: "ITEM_MOD_AGILITY_SHORT", 2: "ITEM_MOD_STAMINA_SHORT",
        3: "ITEM_MOD_INTELLECT_SHORT", 4: "ITEM_MOD_SPIRIT_SHORT"}
SCHOOLS = 7  # armadura (0) + 6 resistências: RESISTANCE<n>_NAME

# Auras de feitiço passivo -> chave (atributo de item no Classic: "1%" de esquiva vale 1)
AURA_SIMPLE = {99: "ITEM_MOD_ATTACK_POWER_SHORT", 124: "ITEM_MOD_RANGED_ATTACK_POWER_SHORT",
               34: "ITEM_MOD_HEALTH_SHORT", 49: "ITEM_MOD_DODGE_RATING_SHORT", 47: "ITEM_MOD_PARRY_RATING_SHORT",
               52: "ITEM_MOD_CRIT_RATING_SHORT", 54: "ITEM_MOD_HIT_RATING_SHORT",
               57: "ITEM_MOD_SPELL_CRIT_RATING_SHORT", 55: "ITEM_MOD_SPELL_HIT_RATING_SHORT",
               161: "ITEM_MOD_HEALTH_REGEN_SHORT", 158: "ITEM_MOD_BLOCK_VALUE_SHORT",
               274: "ITEM_MOD_BLOCK_VALUE_SHORT"}
AURA_STAT, AURA_SKILL, AURA_RESIST, AURA_DAMAGE, AURA_HEALING = 29, 30, 22, 13, 135
AURA_POWER_REGEN, AURA_HEALING_ALT = 85, 115
AURA_RESIST_ALT = 674   # armadura fixa por máscara de escola (ex.: Fortitude of the Scourge, Devotion Aura)
SKILL_DEFENSE = 95


class Wago:
    """Tabelas DB2 em CSV (cache local; baixa o que faltar)."""

    def __init__(self, cache, build, download=True):
        self.folder = os.path.join(cache, build)
        self.build = build
        self.download = download
        self._tables = {}

    def path(self, name, locale=None):
        return os.path.join(self.folder, name + ("." + locale if locale else "") + ".csv")

    def rows(self, name, locale=None):
        key = (name, locale)
        if key in self._tables:
            return self._tables[key]
        path = self.path(name, locale)
        if not os.path.exists(path):
            if not self.download:
                raise SystemExit("wago: tabela %s faltando em %s" % (name, self.folder))
            os.makedirs(self.folder, exist_ok=True)
            url = URL % (name, self.build, "&locale=" + locale if locale else "")
            request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
            with urllib.request.urlopen(request, timeout=120) as response, open(path, "wb") as out:
                out.write(response.read())
        with open(path, encoding="utf-8", newline="") as fh:
            self._tables[key] = list(csv.DictReader(fh))
        return self._tables[key]


def _int(value):
    try:
        return int(float(value))
    except (TypeError, ValueError):
        return 0


def _add(stats, key, value):
    if key and value:
        stats[key] = stats.get(key, 0) + value


def _aura_stats(effects):
    """Atributos das auras de um feitiço passivo ({chave: valor})."""
    stats = {}
    damage = healing = 0
    for e in effects:
        aura, value, misc = _int(e.get("EffectAura")), _int(e.get("EffectBasePointsF")), _int(e.get("EffectMiscValue_0"))
        if aura == AURA_STAT:
            if misc == -1:
                for key in STAT.values():
                    _add(stats, key, value)
            else:
                _add(stats, STAT.get(misc), value)
        elif aura in (AURA_RESIST, AURA_RESIST_ALT):
            for school in range(SCHOOLS):
                if misc & (1 << school):
                    _add(stats, "RESISTANCE%d_NAME" % school, value)
        elif aura == AURA_SKILL and misc == SKILL_DEFENSE:
            _add(stats, "ITEM_MOD_DEFENSE_SKILL_RATING_SHORT", value)
        elif aura == AURA_DAMAGE and misc & 126:
            damage = max(damage, value)
        elif aura in (AURA_HEALING, AURA_HEALING_ALT):
            healing = max(healing, value)
        elif aura == AURA_POWER_REGEN and misc == 0:
            _add(stats, "ITEM_MOD_MANA_REGENERATION_SHORT", value)
        elif aura in AURA_SIMPLE:
            _add(stats, AURA_SIMPLE[aura], value)
    # Dano e cura iguais = "Poder Mágico" (como nos itens); senão cada um na sua chave
    if damage and damage == healing:
        _add(stats, "ITEM_MOD_SPELL_POWER_SHORT", damage)
    else:
        _add(stats, "ITEM_MOD_SPELL_DAMAGE_DONE_SHORT", damage)
        _add(stats, "ITEM_MOD_SPELL_HEALING_DONE_SHORT", healing)
    return stats


def _enchant(row, spell_effects):
    """Atributos e valores ($k1..$k3) de um SpellItemEnchantment."""
    stats, values = {}, []
    for i in range(3):
        kind, points, arg = _int(row.get("Effect_%d" % i)), _int(row.get("EffectPointsMin_%d" % i)), \
            _int(row.get("EffectArg_%d" % i))
        value = points
        if kind == 4:     # resistência (escola 0 = armadura)
            _add(stats, "RESISTANCE%d_NAME" % arg, points)
        elif kind == 5:   # atributo de item
            _add(stats, ITEM_MOD.get(arg), points)
        elif kind == 3:   # feitiço passivo
            aura = _aura_stats(spell_effects.get(arg, []))
            for key, v in aura.items():
                _add(stats, key, v)
            value = next((_int(e.get("EffectBasePointsF")) for e in spell_effects.get(arg, [])), 0)
        values.append(value)
    return stats, values


def _text(name, values):
    """Troca $k1..$k3 pelos valores (o nome do encantamento usa esses marcadores)."""
    return re.sub(r"\$k(\d)", lambda m: str(values[int(m.group(1)) - 1]) if int(m.group(1)) <= len(values) else "?",
                  name or "").strip()


def build(wago, eg, item_name, trainer_limit=6, item_known=None):
    """Monta enchants, options e items (ver o topo). item_name(id) -> nome enUS de um item (ou None);
    item_known(id) -> o item existe no Forever (QuestieDB/EG). Desconhecido, o item que aplica não entra:
    a tabela do cliente traz itens que não existem no Forever (runas do Season of Discovery etc.)."""
    effects_by_spell = defaultdict(list)
    enchant_by_spell = {}
    for e in wago.rows("SpellEffect"):
        spell = _int(e["SpellID"])
        effects_by_spell[spell].append(e)
        if _int(e["Effect"]) == ENCHANT_ITEM and _int(e.get("EffectMiscValue_0")):
            enchant_by_spell[spell] = _int(e["EffectMiscValue_0"])
    names = {_int(r["ID"]): r["Name_lang"] for r in wago.rows("SpellName")}
    slots_by_spell, filters = {}, {}
    for r in wago.rows("SpellEquippedItems"):
        spell = _int(r["SpellID"])
        if spell not in enchant_by_spell:
            continue
        cls, inv, sub = _int(r["EquippedItemClass"]), _int(r["EquippedItemInvTypes"]), _int(r["EquippedItemSubclass"])
        slots = _slots(cls, inv, sub)
        if slots:
            slots_by_spell[spell] = slots
            filters[spell] = (cls, inv, sub)   # o addon confere com o item planejado
    sie = {_int(r["ID"]): r for r in wago.rows("SpellItemEnchantment")}
    sie_pt = {_int(r["ID"]): r for r in wago.rows("SpellItemEnchantment", "ptBR")}
    # Profissão do feitiço; o nível exigido vem do treinador no EG (o MinSkillLineRank do DB2 é 1)
    profession = {}
    for r in wago.rows("SkillLineAbility"):
        spell = _int(r["Spell"])
        if spell in enchant_by_spell:
            profession[spell] = (_int(r["SkillLine"]), eg.trainer_rank.get(spell, 0))
    item_effect = {_int(r["ID"]): r for r in wago.rows("ItemEffect")}
    learn_items, use_items = defaultdict(set), defaultdict(set)
    for r in wago.rows("ItemXItemEffect"):
        effect = item_effect.get(_int(r["ItemEffectID"]))
        if not effect:
            continue
        spell, trigger = _int(effect["SpellID"]), _int(effect["TriggerType"])
        if spell not in enchant_by_spell:
            continue
        if trigger == TRIGGER_LEARN:
            learn_items[spell].add(_int(r["ItemID"]))
        elif trigger == TRIGGER_USE:
            use_items[spell].add(_int(r["ItemID"]))
    trainers = defaultdict(list)
    for spell, npcs in eg.trainer_spells.items():
        trainers[spell] = sorted(npcs)[:trainer_limit]
    quests = defaultdict(set)
    for qid, quest in eg.quests.items():
        spell = ((quest.get("rewards") or {}).get("spellId"))
        if isinstance(spell, int) and spell in enchant_by_spell:
            quests[spell].add(qid)

    enchants, options, items = {}, [], {}
    for spell in sorted(slots_by_spell):
        label = names.get(spell, "")
        if label.startswith("QA") or spell not in enchant_by_spell:
            continue
        enchant = enchant_by_spell[spell]
        row = sie.get(enchant)
        if not row:
            continue
        sources = []
        if spell in profession:
            skill, rank = profession[spell]
            sources.append("p%d:%d" % (skill, rank) if rank else "p%d" % skill)
        sources += ["t%d" % npc for npc in trainers.get(spell, [])]
        for item in sorted(learn_items.get(spell, ())):
            sources.append("f%d" % item)
            items[item] = item_name(item) or ""
        # Item que aplica: só quando não há receita de profissão (o pergaminho repetiria a receita)
        if spell not in profession:
            for item in sorted(use_items.get(spell, ())):
                name = item_name(item) or ""
                if not name.startswith("QA") and (item_known is None or item_known(item)):
                    sources.append("u%d" % item)
                    items[item] = name
        sources += ["q%d" % q for q in sorted(quests.get(spell, ()))]
        if not sources:
            continue
        if enchant not in enchants:
            stats, values = _enchant(row, effects_by_spell)
            pt = sie_pt.get(enchant)
            enchants[enchant] = (_text(row["Name_lang"], values), _text(pt["Name_lang"], values) if pt else "", stats)
        options.append((spell, enchant, slots_by_spell[spell], label, sources) + filters[spell])
    return enchants, options, items
