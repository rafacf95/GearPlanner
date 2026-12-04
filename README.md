# Gear Planner

Plan your best-in-slot gear right on the character window of **WoW Forever**, and see where every
piece comes from: dungeon boss, trash, quest chain, vendor, craft or container.

> **WoW Forever only** (Interface 16001). It is not made for Retail, Classic Era or other clients.

**Download:** [CurseForge](https://www.curseforge.com/projects/1844801) · [GitHub Releases](../../releases)

*Versão em português abaixo.*

## Features

### Plans on the character window
- A **Planner** tab on the character window (below Statistics), with a slot layout like the
  character sheet and a 3D model wearing the plan (drag to turn it). Without the character window
  open, it opens in its own window.
- **Several plans per character**: create, rename, delete and switch between them.
- Add items by **dragging** them onto a slot, **Shift+clicking** a link, typing an **item ID**,
  pasting a **link** or **searching by name**.
- A **check mark** on what you already own: equipped, in your bags or in your bank (open the bank
  once to include it).
- Item level on every slot, the plan's average item level and how many pieces you own.
- Right-click a slot to **use the item you have equipped**, clear the slot or add a note.

### Search by name
- Type part of a name in the item box: a list opens next to the planner with icon, name in quality
  color and item level. Words in any order, no capitals or accents needed; with a slot selected,
  only items that fit it are listed. Arrow keys and Enter, or click, to add.

### Where each item comes from
- Select a slot and the right column shows how to get the item, grouped by topic: **dungeon
  bosses** (cards, with drop chance when known), **dungeon trash**, **quests** with the full **quest chain** step by
  step, **vendors** of your faction, **drops**, **world drops**, **containers**, **crafted items**
  (profession, recipe and where to get the recipe) and **upgrades** such as Tier 0.5 (the original
  item and where it drops). Items that come inside a box show where the box comes from.
- Chains with **several prerequisites** show every quest line, each in a **collapsible box** named
  after its first quest (steps done / total); the box with your next step opens by itself. **Click
  a quest** to get its Wowhead link to copy.
- **Works on its own**: the addon ships its own source data. Quests for another faction or class
  are hidden.
- When no source is known, a **Check on Wowhead** button gives you the item's Wowhead link to copy.

### Enchants
- A small enchant slot next to head, neck, shoulders, back, chest, wrist, hands, legs, feet and the weapon
  slots. Click it to choose from the enchants that fit the planned item (two-hand enchants only on
  two-handers, shield enchants on shields, scopes on ranged weapons) or type to filter; right-click
  removes it.
- Where to get each enchant: profession and skill, trainers of your faction, the formula or item and
  where it comes from, or the quest. Forever's own enchants are included.

### Stats and sharing
- Total stats of the plan (items and enchants) and the **difference to what you have equipped**;
  crit, hit, dodge, parry, block and expertise as **percentages**, as in the game tooltip, and
  weapon DPS.
- **Export** a plan as a short code (items and enchants) and **import** it on another character or
  share it; import also accepts a **Wowhead gear planner** link (or its `[gear-planner=...]` code),
  with items and enchants (random "of the ..." items included), and a plain list of item IDs or
  links. Importing always creates a new plan with the name you choose.
- Learns while you play: looted items, quest rewards and the recipes of your professions become
  sources for every character on your account.

## Optional addons

Gear Planner reads these addons at run time when they are installed (each one can be turned off in
the options):

- **ForeverDungeonJournal**: boss portraits and levels, Forever's own dungeons and raids, the Tier
  0.5 chains; click a boss card to open it in the journal.
- **Questie**: always up-to-date quest, drop and vendor data.

## Commands

| Command | What it does |
|---|---|
| `/bis` or `/gearplanner` | Opens the planner (`/bis` only if no other addon uses it) |
| `/bis options` | Opens the options (also in Esc > Options > AddOns > Gear Planner) |
| `/bis debug <name>` | Diagnostic report to copy into a bug report: `gear`, `data [item ids or links]`, `charframe`, `profession`, `search [text]`, `enchant` |

## Installation

The easiest way is the [CurseForge](https://www.curseforge.com/projects/1844801) app, which also
keeps the addon up to date. To install by hand:

1. Download the latest zip from [CurseForge](https://www.curseforge.com/projects/1844801) or from
   [Releases](../../releases).
2. Extract it into `World of Warcraft\_forever_\Interface\AddOns`, so that you get
   `AddOns\GearPlanner\GearPlanner.toc`.
3. Restart the game or type `/reload`.

Languages: English and Português (Brasil). Other clients show English.

## Bug reports and suggestions

Open an [issue](../../issues). If an item shows a wrong or missing source, attach the output of
`/bis debug data <item ID or link>`; it shows where each line came from.

## Development

### Built-in data

The `Data` folder is generated, not written by hand:

```
python tools\extract_data.py
```

It reads:

- the installed **QuestieDB** addon (default `E:\World of Warcraft\_forever_\Interface\AddOns\QuestieDB`,
  or `--questie <folder>`, or the `GEARPLANNER_QUESTIEDB` environment variable);
- the **EG Link Forever** datasets, cloned under `tools\.cache` (sparse checkout of `data/wowf` from
  [eg-link-output-wowf](https://github.com/JIVESCORP/eg-link-output-wowf); update with
  `git -C tools\.cache\eg-link-output-wowf pull`);
- the **WoW Forever client tables** from [wago.tools](https://wago.tools) (enchants), downloaded once
  into `tools\.cache\wago\<build>` (`--offline` uses the cache only).

Run it again when QuestieDB or the EG Link data change, then check the summary it prints.

### Tests

```
python tests\run.py          # harness in Lua 5.1 (lupa) for three client variants, plus the extractor tests
python tests\verify_l10n.py  # every L["..."] has a ptBR translation; no accented text outside L
```

Both need Python 3 and `lupa` (`python -m pip install lupa`). Expected: `TOTAL DE FALHAS: 0` and
`PROBLEMAS: 0`.

### Releases

Pushing a `v*` tag runs the BigWigs packager (`.github/workflows/release.yml`), which uploads to
CurseForge and GitHub Releases: `v1.2.0` is a release, `v1.2.0-beta1` a beta, `v1.2.0-alpha1` an
alpha. `.pkgmeta` keeps tests, tools and repository files out of the package.

## License

Gear Planner is free software under the [GNU General Public License v3](LICENSE) (or later). See
[NOTICE](NOTICE) for the copyright and the credits for the built-in data: QuestieDB (GPLv3), EG Link
Forever by [Efficient Games](https://efficient.games) (CC BY 4.0; the data was changed: selected,
merged across client builds and summarized) and the WoW Forever client tables via wago.tools.
World of Warcraft is a trademark of Blizzard Entertainment; Gear Planner is not affiliated with
Blizzard.

---

## Português

Planeje o seu equipamento ideal (BiS) na janela de personagem do **WoW Forever** e veja de onde vem
cada peça: boss de dungeon, trash, chain de quests, vendedor, profissão ou caixa.

> **Somente WoW Forever** (Interface 16001).

### O que faz
- **Aba "Planejador"** na janela de personagem (abaixo de Estatísticas), com os espaços como na
  ficha do personagem e um boneco 3D vestindo o plano. Com a janela de personagem fechada, abre numa
  janela própria.
- **Vários planos por personagem**; itens por arrastar, Shift+clique num link, ID, link colado ou
  **pesquisa pelo nome** (palavras em qualquer ordem, sem precisar de maiúsculas ou acentos).
- **Marca de "já tenho"** (equipado, bolsas ou banco), item level e média do plano; com o botão
  direito no espaço: **usar o item equipado**, limpar o espaço ou escrever uma nota.
- **De onde vem cada item**, por tópico: bosses (com a chance de drop), trash de dungeon, quests com a **chain**
  passo a passo, vendedores da sua facção, drops, baús, itens **fabricados** (profissão e receita),
  **versões melhoradas** como o Tier 0.5 (o item original e onde cai) e itens que vêm **dentro de
  caixas**. Funciona sem outros addons: a base de dados vem junto. Sem origem conhecida, o botão
  **Consultar no Wowhead** dá o link do item para copiar.
- **Chains com vários pré-requisitos**: todas as linhas de quests, cada uma numa **caixa que abre e
  fecha** com o nome da primeira quest (feitos / total); a caixa do próximo passo já vem aberta.
  **Clicar numa quest** dá o link dela no Wowhead para copiar.
- **Encantamentos**: espaço pequeno ao lado de cabeça, pescoço, ombros, capa, peito, pulsos, mãos, pernas,
  pés e armas; só aparecem os que servem para o item planejado; mostra de onde vem cada um.
- **Atributos** do plano (itens e encantamentos) comparados com o que você usa, com crítico, hit,
  esquiva, aparo, bloqueio e expertise em **porcentagem**, como no tooltip do jogo; **exportar e
  importar** planos por código, por link do gear planner do Wowhead ou por lista de itens (importar
  sempre cria um plano novo, com o nome que você escolher).
- **Addons opcionais**: ForeverDungeonJournal (retratos dos bosses, dungeons do Forever, chains do
  Tier 0.5) e Questie (dados sempre atualizados).

### Comandos
`/bis` ou `/gearplanner` abre o planejador; `/bis options` abre as opções; `/bis debug <nome>` gera
um relatório para relatar problemas (`gear`, `data`, `charframe`, `profession`, `search`, `enchant`).

### Instalação
Pelo app do [CurseForge](https://www.curseforge.com/projects/1844801) ou extraindo o zip em
`World of Warcraft\_forever_\Interface\AddOns` (fica `AddOns\GearPlanner\GearPlanner.toc`).

### Problemas e sugestões
Abra uma [issue](../../issues). Se a origem de um item estiver errada ou faltando, anexe a saída de
`/bis debug data <ID ou link do item>`.

### Licença
Software livre sob a [GNU GPL v3](LICENSE) (ou posterior). Veja o [NOTICE](NOTICE) para o
copyright e os créditos dos dados (QuestieDB, EG Link Forever da Efficient Games sob CC BY 4.0 e as
tabelas do cliente via wago.tools).
