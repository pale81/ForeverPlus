# Builds Data/TalentValues.lua: what each talent point of a damage or tank template is worth, measured with the
# WoWSims Forever simulator (MIT). Healer templates get no values: the simulator has no healing rotations for them.
#
# Usage: python3 -I tools/build_talent_values.py <WoWSims checkout> <wowsimcli> <folder with the client CSV files>
#            [--iterations N] [--check]
# --check only runs each template once and prints its base values, without writing the data file.
# The CSV folder needs TraitNodeEntry and TraitNodeXTraitNodeEntry (wago.tools/db2, the build in TalentPresets.lua).
#
# Per template: a base run with the template's talents, then for each talent in the template a run without it
# (worth per point: the loss divided by its ranks) and for each talent below its maximum a run with one rank more
# (worth of the next ranks). The simulator does not check row gates or prerequisites; the planner still does.
# Values are percent of the base run: damage per second for damage templates, for tanks the threat per second
# gained plus the damage taken per second avoided.
import csv
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ADDON = os.path.dirname(HERE)
SIMS = os.path.join(HERE, 'talent_sims')
ITERATIONS = 10000

# (class file, template index) -> setup: a file in tools/talent_sims, or a WoWSims file and extra lines.
SETUPS = {
    ('SHAMAN', 1): ('wowsims', 'ui/specs/shaman/elemental/defaults.siml', ''),
    ('SHAMAN', 2): ('wowsims', 'ui/specs/shaman/enhancement/builds/default.build.json', ''),
    ('SHAMAN', 4): ('wowsims', 'ui/specs/shaman/enhancement/builds/default.build.json', ''),
    ('DRUID', 1): ('wowsims', 'ui/specs/druid/balance/defaults.siml', ''),
    ('DRUID', 2): ('local', 'DRUID_2.siml', ''),
    ('DRUID', 4): ('local', 'DRUID_4.siml', ''),
    ('HUNTER', 1): ('wowsims', 'ui/specs/hunter/dps/builds/bm.siml', ''),
    ('HUNTER', 2): ('wowsims', 'ui/specs/hunter/dps/builds/mm.siml', ''),
    ('HUNTER', 3): ('wowsims', 'ui/specs/hunter/dps/builds/sv_weave.siml', ''),
    ('HUNTER', 4): ('wowsims', 'ui/specs/hunter/dps/builds/bm.siml', ''),
    ('PALADIN', 2): ('wowsims', 'ui/specs/paladin/protection/defaults.siml', ''),
    ('PALADIN', 3): ('wowsims', 'ui/specs/paladin/retribution/builds/unsealed_wrath.siml',
                     'use "../apls/uw_sor_sof.apl.siml"'),
    ('PALADIN', 4): ('wowsims', 'ui/specs/paladin/retribution/builds/holy_shock.siml',
                     'use "../apls/holy_shock.apl.siml"'),
    ('ROGUE', 1): ('local', 'ROGUE_1.siml', ''),
    ('ROGUE', 2): ('local', 'ROGUE_2.siml', ''),
    ('ROGUE', 3): ('local', 'ROGUE_3.siml', ''),
    ('ROGUE', 4): ('local', 'ROGUE_4.siml', ''),
    ('MAGE', 1): ('local', 'MAGE_1.siml', ''),
    ('MAGE', 2): ('local', 'MAGE_2.siml', ''),
    ('MAGE', 3): ('local', 'MAGE_3.siml', ''),
    ('MAGE', 4): ('local', 'MAGE_4.siml', ''),
    ('PRIEST', 3): ('wowsims', 'ui/specs/priest/dps/defaults.siml', ''),
    ('PRIEST', 4): ('wowsims', 'ui/specs/priest/dps/defaults.siml', ''),
    ('WARLOCK', 1): ('wowsims', 'ui/specs/warlock/dps/builds/aff_wrack.build.json', ''),
    ('WARLOCK', 2): ('wowsims', 'ui/specs/warlock/dps/builds/demo_shadow_brand.build.json', ''),
    ('WARLOCK', 3): ('wowsims', 'ui/specs/warlock/dps/builds/destro.build.json', ''),
    ('WARLOCK', 4): ('wowsims', 'ui/specs/warlock/dps/builds/sm_ruin.build.json', ''),
    ('WARRIOR', 1): ('local', 'WARRIOR_1.siml', ''),
    ('WARRIOR', 2): ('local', 'WARRIOR_2.siml', ''),
    ('WARRIOR', 3): ('local', 'WARRIOR_3.siml', ''),
    ('WARRIOR', 4): ('local', 'WARRIOR_4.siml', ''),
}
TANKS = {('PALADIN', 2), ('WARRIOR', 3), ('WARRIOR', 4), ('DRUID', 4)}
TREE_FILE = {
    'SHAMAN': 'shaman', 'DRUID': 'druid', 'HUNTER': 'hunter', 'PALADIN': 'paladin', 'ROGUE': 'rogue',
    'MAGE': 'mage', 'PRIEST': 'priest', 'WARLOCK': 'warlock', 'WARRIOR': 'warrior',
}


def read_presets():
    """{class file: [(index, name, {nodeID: rank})]} from Data/TalentPresets.lua."""
    text = open(os.path.join(ADDON, 'Data', 'TalentPresets.lua'), encoding='utf-8').read()
    presets = {}
    for block in re.finditer(r'\t([A-Z]+) = \{\n(.*?)\n\t\},', text, re.S):
        rows = re.findall(r'en = "([^"]*)", points = "[^"]*", ranks = "([^"]*)"', block.group(2))
        presets[block.group(1)] = [
            (i + 1, name, {int(a): int(b) for a, b in (x.split(':') for x in ranks.split(','))})
            for i, (name, ranks) in enumerate(rows)]
    return presets


def node_definitions(csv_folder):
    def rows(name):
        with open(os.path.join(csv_folder, name + '.csv'), newline='', encoding='utf-8-sig') as f:
            return list(csv.DictReader(f))
    entries = {r['ID']: int(r['TraitDefinitionID']) for r in rows('TraitNodeEntry')}
    nodes = {}
    for r in rows('TraitNodeXTraitNodeEntry'):
        nodes.setdefault(int(r['TraitNodeID']), entries[r['TraitNodeEntryID']])
    return nodes


class Simulator:
    def __init__(self, repo, cli, iterations):
        self.repo, self.cli, self.iterations = repo, cli, iterations

    def convert_json(self, text, folder):
        # WoWSims keeps some gear sets and rotations as JSON: print them as SIML next to the original.
        for path in re.findall(r'^use "([^"]+)\.siml"', text, re.M):
            full = os.path.normpath(os.path.join(folder, path + '.siml'))
            source = full[:-len('.siml')] + '.json'
            if not os.path.exists(full) and os.path.exists(source):
                spec = re.search(r'^spec (\S+)', text, re.M)
                kind = 'apl' if path.endswith('.apl') else 'gear'
                args = [self.cli, 'siml', 'print', '-kind', kind] + (['-spec', spec.group(1)] if kind == 'apl' else [])
                out = subprocess.run(args + [source], capture_output=True, text=True, check=True).stdout
                open(full, 'w', encoding='utf-8').write(out)

    def setup(self, key):
        kind, path, extra = SETUPS[key]
        if kind == 'local':
            text, folder = open(os.path.join(SIMS, path), encoding='utf-8').read(), self.repo
            for common in re.findall(r'^// common: (\w+)', text, re.M):
                text += '\n' + open(os.path.join(SIMS, 'common_%s.siml' % common), encoding='utf-8').read()
        elif path.endswith('.json'):
            folder = self.repo
            text = subprocess.run([self.cli, 'siml', 'print', '-kind', 'siml', os.path.join(self.repo, path)],
                                  capture_output=True, text=True, check=True).stdout
        else:
            folder = os.path.dirname(os.path.join(self.repo, path))
            text = open(os.path.join(self.repo, path), encoding='utf-8').read()
        if extra:
            text = re.sub(r'^(talents "[^"]*"\n)', r'\1%s\n' % extra, text, count=1, flags=re.M)
        if not re.search(r'^encounter:', text, re.M):
            text += '\n' + open(os.path.join(SIMS, 'common_encounter.siml'), encoding='utf-8').read()
        text = re.sub(r'^sim:.*\n', '', text, flags=re.M)
        text += '\nsim: iterations %d\n' % self.iterations
        if not re.search(r'^talents ', text, re.M):
            text = re.sub(r'^(spec \S+\n)', r'\1talents ""\n', text, count=1, flags=re.M)
        self.convert_json(text, folder)
        return text, folder

    def run(self, text, folder, talents):
        path = os.path.join(folder, '_talent_values.siml')
        open(path, 'w', encoding='utf-8').write(re.sub(r'^talents "[^"]*"', 'talents "%s"' % talents, text,
                                                       count=1, flags=re.M))
        result = subprocess.run([self.cli, 'sim', '--infile', path, '--outfile', path + '.json'],
                                capture_output=True, text=True, cwd=self.repo)
        if result.returncode:
            raise RuntimeError(result.stderr[-400:])
        data = json.load(open(path + '.json'))
        if data.get('error'):
            raise RuntimeError(str(data['error'])[:400])
        player = data['raidMetrics']['parties'][0]['players'][0]
        return player['dps']['avg'], player['threat']['avg'], player['dtps']['avg']


def encode(trees, ranks):
    parts = [''.join(str(ranks.get(t['definitionId'], 0)) for t in tree['talents']).rstrip('0') for tree in trees]
    while parts and not parts[-1]:
        parts.pop()
    return '-'.join(parts)


def score(base, result, tank):
    if not tank:
        return 100 * (result[0] - base[0]) / base[0]
    return 100 * (result[1] - base[1]) / base[1] + 100 * (base[2] - result[2]) / base[2]


def measure(sim, key, ranks, trees, nodes):
    text, folder = sim.setup(key)
    tank = key in TANKS
    by_definition = {d: n for n, d in nodes.items()}
    template = {nodes[n]: r for n, r in ranks.items()}
    base = sim.run(text, folder, encode(trees, template))
    if not base[0] > 0:
        raise RuntimeError('%s %d: the base run deals no damage' % key)
    values = {}
    for tree in trees:
        for talent in tree['talents']:
            definition, rank, top = talent['definitionId'], template.get(talent['definitionId'], 0), talent['maxPoints']
            node = by_definition.get(definition)
            if node is None:
                continue
            per_point = next_point = None
            if rank > 0:
                changed = dict(template)
                changed[definition] = 0
                per_point = -score(base, sim.run(text, folder, encode(trees, changed)), tank) / rank
            if rank < top:
                changed = dict(template)
                changed[definition] = rank + 1
                next_point = score(base, sim.run(text, folder, encode(trees, changed)), tank)
            row = [max(0.0, per_point if r <= rank else next_point) for r in range(1, top + 1)]
            if any(v >= 0.005 for v in row):
                values[node] = row
    return base, values


def main():
    args = sys.argv[1:]
    iterations = ITERATIONS
    check = '--check' in args
    if check:
        args.remove('--check')
    if '--iterations' in args:
        i = args.index('--iterations')
        iterations = int(args[i + 1])
        del args[i:i + 2]
    repo, cli, csv_folder = args
    sim = Simulator(os.path.abspath(repo), os.path.abspath(cli), iterations)
    nodes = node_definitions(csv_folder)
    presets = read_presets()
    version = subprocess.run([sim.cli, 'version'], capture_output=True, text=True).stdout.strip()
    lines = [
        '-- Generated by tools/build_talent_values.py with the WoWSims Forever simulator (MIT, %s),' % version,
        '-- %d iterations per run, one level 63 target, 180 +- 5 seconds. See DATA-SOURCES.md.' % iterations,
        '-- Class file -> template index -> { [nodeID] = { percent per rank, ... } }: what each rank adds, in percent',
        '-- of the template\'s damage per second (tanks: threat per second gained plus damage taken per second avoided).',
        'local _, ns = ...',
        'ns.TalentValues = {',
    ]
    for cls in TREE_FILE:
        trees = json.load(open(os.path.join(repo, 'ui', 'sim', 'talents', 'trees', TREE_FILE[cls] + '.json')))
        lines.append('\t%s = {' % cls)
        for index, name, ranks in presets[cls]:
            key = (cls, index)
            if key not in SETUPS:
                continue
            tag = '%s_%d' % key
            if check:
                try:
                    text, folder = sim.setup(key)
                    base = sim.run(text, folder, encode(trees, {nodes[n]: r for n, r in ranks.items()}))
                    print('%s %s: %.0f DPS, %.0f threat/s, %.0f damage taken/s' % ((tag, name) + base), flush=True)
                except (RuntimeError, subprocess.CalledProcessError) as error:
                    print('%s %s: %s' % (tag, name, str(error).strip().splitlines()[-1]), flush=True)
                continue
            base, values = measure(sim, key, ranks, trees, nodes)
            print('%s %s: base %.1f DPS, %d valued talents' % (tag, name, base[0], len(values)), flush=True)
            lines.append('\t\t-- %s %d (%s): base %.0f DPS%s' % (
                cls, index, name, base[0], ', %.0f threat/s, %.0f damage taken/s' % base[1:] if key in TANKS else ''))
            lines.append('\t\t[%d] = {' % index)
            for node in sorted(values):
                lines.append('\t\t\t[%d] = { %s },' % (node, ', '.join('%.2f' % v for v in values[node])))
            lines.append('\t\t},')
        lines.append('\t},')
    lines.append('}')
    if check:
        return
    open(os.path.join(ADDON, 'Data', 'TalentValues.lua'), 'w', encoding='utf-8').write('\n'.join(lines) + '\n')


if __name__ == '__main__':
    main()
