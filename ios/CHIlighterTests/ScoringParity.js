// What the website's own scoring and lookup code gives for a few fixed
// inputs, written to ScoringParity.json, which ScoringParityTests compares
// with the Swift port (Features/Scoring). The functions are taken out of
// apps/chi27.py as they are, not retyped, so a change there shows up here.
//
//   node ios/CHIlighterTests/ScoringParity.js [path/to/apps/chi27.py] [--record]
//
// Without a path it reads apps/chi27.py of the repository this file is in.
// OpenAlex is never called unless --record is given: its answers are kept in
// OpenAlexFixtures.json (one per address asked), which the Swift tests also use.

'use strict';
const fs = require('fs');
const path = require('path');

const args = process.argv.slice(2);
const record = args.includes('--record');
const source = args.find(function (a) { return !a.startsWith('--'); }) ||
  path.resolve(__dirname, '../../apps/chi27.py');
const here = __dirname;
const indexFile = path.resolve(here, '../Data/index.json');
const fixturesFile = path.join(here, 'OpenAlexFixtures.json');

// The settings script, out of the Python file.
const py = fs.readFileSync(source, 'utf8');
const start = py.indexOf('_JS_SETTINGS = r"""');
if (start < 0) throw new Error('no _JS_SETTINGS in ' + source);
const js = py.slice(start + '_JS_SETTINGS = r"""'.length, py.indexOf('"""', start + 20));

// One top-level declaration of the script (two spaces in), up to the next
// statement at that depth. Its closing brace or bracket belongs to it.
function declaration(name) {
  const lines = js.split('\n');
  const head = new RegExp('^  (function ' + name + '\\b|const ' + name + ' =|let ' + name + ' =)');
  const at = lines.findIndex(function (l) { return head.test(l); });
  if (at < 0) throw new Error('not found in the settings script: ' + name);
  let end = at + 1;
  while (end < lines.length && !/^  [^\s})\]]/.test(lines[end])) end++;
  return lines.slice(at, end).join('\n');
}

const NAMES = [
  'stem', 'norm', 'inField', 'hit', 'hitTopic', 'papersWith', 'dfOf', 'indexPromise', 'loadIndex',
  'GENERIC', 'wordsOf', 'termsOf', 'lookUp', 'rarity', 'PROFILE_TERMS', 'paperProfile', 'profileCloseness',
  'toScale', 'KEYWORD_POINTS', 'computeScores', 'MAX_KEYWORDS', 'generateKeywords',
  'ORCID_RE', 'getJSON', 'papersLabel', 'instNames', 'MAX_PLACES', 'recentPlaces', 'PLACE_LOOKS', 'plain',
  'fits', 'closest', 'searchPeople', 'HCI_FILTER', 'deepSeen', 'searchDeep', 'merged', 'fetchWorks',
];
const code = NAMES.map(declaration).join('\n');

// What the browser would have provided.
const fixtures = fs.existsSync(fixturesFile) ? JSON.parse(fs.readFileSync(fixturesFile, 'utf8')) : {};
const asked = [];
async function fakeFetch(url) {
  asked.push(url);
  if (url.indexOf('/chi27/index.json') === 0) {
    const body = fs.readFileSync(indexFile, 'utf8');
    return { ok: true, status: 200, json: async function () { return JSON.parse(body); } };
  }
  if (!(url in fixtures)) {
    if (!record) return { ok: false, status: 599, json: async function () { return null; } };
    const r = await fetch(url, { headers: { Accept: 'application/json' } });
    fixtures[url] = r.ok ? await r.json() : { __status: r.status };
  }
  const body = fixtures[url];
  if (body && body.__status) return { ok: false, status: body.__status, json: async function () { return null; } };
  return { ok: true, status: 200, json: async function () { return JSON.parse(JSON.stringify(body)); } };
}
const window = { chi27Tiers: function () { return [10, 40, 70]; } };

const site = new Function('window', 'fetch',
  code + '\nreturn { stem, norm, hit, hitTopic, papersWith, dfOf, loadIndex, wordsOf, termsOf, lookUp, rarity, ' +
  'paperProfile, profileCloseness, toScale, computeScores, generateKeywords, ORCID_RE, instNames, recentPlaces, ' +
  'plain, fits, closest, searchPeople, searchDeep, merged, fetchWorks, getJSON };')(window, fakeFetch);

// --- The inputs ---------------------------------------------------------------
// A made-up researcher's papers, as paperProfile takes them (title, abstract),
// with OpenAlex-style keywords for generateKeywords.
const WORKS = [
  { title: 'Haptic Gloves for Virtual Reality: Rendering Stiffness with Electro-Tactile Feedback',
    abstract: 'We present a lightweight haptic glove that renders the stiffness of virtual objects using electro-tactile ' +
      'stimulation of the fingertips. In a user study with 18 participants, the glove improved grasp realism in virtual ' +
      'reality and reduced task completion time compared with vibrotactile feedback.',
    kws: ['Haptic feedback', 'Virtual reality', 'Electrotactile stimulation', 'Wearable devices'] },
  { title: 'Wrist-Worn Gesture Recognition with Bio-Acoustic Sensing',
    abstract: 'Smartwatches offer small screens. We sense micro-gestures of the hand through bio-acoustic signals ' +
      'propagating through the wrist, recognising 12 gestures with 94% accuracy across 20 users. We discuss ' +
      'applications for always-available input on wearable devices.',
    kws: ['Gesture recognition', 'Wearable devices', 'Smartwatch', 'Acoustic sensing'] },
  { title: 'Feeling the Beat: Vibrotactile Music for Deaf and Hard-of-Hearing Listeners',
    abstract: 'Music is a multisensory experience. We co-designed a vibrotactile vest with deaf and hard of hearing ' +
      'participants (N=12) that maps rhythm and pitch to the torso, and report on how it changed their experience of ' +
      'live performances. Accessibility of music remains an open challenge.',
    kws: ['Haptic feedback', 'Accessibility', 'Deaf and hard of hearing', 'Music'] },
  { title: 'Mid-Air Haptics in Mixed Reality Interfaces',
    abstract: 'Ultrasound arrays can create tactile sensations in mid-air. We investigate how mid-air haptic feedback ' +
      'supports pointing and selection in mixed reality head-mounted displays, and find that it improves accuracy ' +
      'without slowing users down.',
    kws: ['Haptic feedback', 'Mixed reality', 'Ultrasound', 'Pointing'] },
  { title: 'Jürgen’s Café: Accents, Plurals & Numbers in 3D Interfaces (2024)',
    abstract: 'Naïve résumés, technologies, watches, boxes, classes and analyses: a test of the text normalisation, ' +
      'with gestures and wearables, eye-tracking and virtual-reality headsets.',
    kws: ['Eye tracking', 'Virtual reality', 'Head-mounted display'] },
  { title: 'Fabricating Soft Robotic Interfaces with Shape-Changing Textiles',
    abstract: 'We present a fabrication pipeline for pneumatic shape-changing textiles that act as soft robotic interfaces. ' +
      'Designers can prototype actuated garments and furniture with off-the-shelf materials.',
    kws: ['Soft robotics', 'Shape-changing interfaces', 'Digital fabrication', 'E-textiles'] },
];

const KW = function (list, auto) { return list.map(function (k) { return { k: k, auto: !!auto }; }); };
const TEN = ['haptics', 'wearables', 'virtual reality', 'gesture', 'accessibility', 'eye tracking',
             'Carnegie Mellon University', 'hand pose tracking', 'best paper', 'zzqx nothing'];

async function main() {
  const ix = await site.loadIndex();
  const out = { source: path.basename(source), total: ix.ids.length, cases: [], norm: {}, keywords: {}, search: {} };

  // norm and stem on awkward strings (also checked against the Python ones by the test's own list)
  ['Jürgen Müller', 'Ñandú CAFÉ', 'technologies', 'watches', 'boxes', 'classes', 'analysis', 'status', 'bus',
   'devices', 'glasses', 'studies', 'ies', 'flies', 'buzzes', 'wishes', 'R2-D2s', '3D-printed 10,000 users’',
   'İstanbul', 'ﬁnal ﬂow', 'Œuvre', 'naïve résumé', '  multiple   spaces  ', '', 'x', 'eyes', 'gas', 'ﬀ',
   'Ångström', 'Straße', 'áb', 'Ǆemal', 'emoji 😀 test', 'Ⅻ roman', '½ half', 'KK kelvin', 'ß'].forEach(function (s) {
    out.norm[s] = site.norm(s);
  });
  // ... and the Python ones (_stem, _norm_text) on the same strings, taken out of the file the same way
  const pyCode = [
    'import json, re, sys, unicodedata',
    'src = open(sys.argv[1], encoding="utf-8").read()',
    'for name in ("_stem", "_norm_text"):',
    '    i = src.index("def " + name + "(")',
    '    exec(src[i:src.index("\\n\\n\\n", i)])',
    'print(json.dumps({s: _norm_text(s) for s in json.load(sys.stdin)}))',
  ].join('\n');
  out.pyNorm = JSON.parse(require('child_process').execFileSync('python3', ['-I', '-c', pyCode, source],
    { input: JSON.stringify(Object.keys(out.norm)), encoding: 'utf8' }));

  function scoreCase(name, keywords, vec, muted) {
    const r = site.computeScores(ix, keywords, vec, muted);
    out.cases.push({ name: name, keywords: keywords, vec: vec, muted: muted || null,
                     scores: r.scores, counts: r.counts, matched: r.matched, total: r.total });
  }

  // 1. keywords only
  scoreCase('keywords only', KW(['haptics', 'wearables', 'virtual reality', 'gesture']), null, null);
  scoreCase('ten keywords', KW(TEN), null, null);
  // a topic (the switched-off topic picker can still be in a saved profile)
  scoreCase('topic', [{ k: 'Accessibility', auto: false, topic: 't1', terms: ['accessibility', '^blind', 'screen reader', 'deaf'] },
                      { k: 'Play', auto: false, topic: 't2', terms: ['^play', 'game', 'gamification'] }], null, null);

  // 2. made-up papers
  const vec = site.paperProfile(ix, WORKS);
  const gen = site.generateKeywords(ix, WORKS);
  out.profile = { works: WORKS, vec: vec, generated: gen };
  scoreCase('papers only', [], vec, null);
  // 3. papers, their generated keywords minus one (muted), added keywords
  const auto = KW(gen.slice(1), true);
  scoreCase('papers + keywords + muted', auto.concat(KW(['eye tracking', 'Scott Hudson', 'workshop'])), vec, [site.norm(gen[0] || 'haptic')]);
  // 4. papers and ten added keywords (the timing case)
  scoreCase('papers + ten keywords', KW(gen, true).concat(KW(TEN)), vec, null);
  // auto keywords and no paper profile (a profile from an earlier version)
  scoreCase('auto keywords without papers', KW(gen, true), null, null);

  // 5. a real person's papers, read the way the site reads them (fetchWorks)
  const realWorks = (await site.fetchWorks('id:A5052623072')).filter(function (w) { return w.title; });
  const realVec = site.paperProfile(ix, realWorks);
  const realGen = site.generateKeywords(ix, realWorks);
  out.real = { key: 'id:A5052623072', works: realWorks, vec: realVec, generated: realGen };
  scoreCase('real person', KW(realGen, true), realVec, null);
  // the same works with fewer than 8 (the one-offs branch of generateKeywords)
  out.few = { works: realWorks.slice(0, 5), generated: site.generateKeywords(ix, realWorks.slice(0, 5)),
              vec: site.paperProfile(ix, realWorks.slice(0, 5)) };

  // 6. finding people: the quick search, the HCI one, everyone, in the order the page lists them
  for (const q of ['ben shneiderman', 'james landay']) {
    const s = { quick: null, afterHci: null, final: null, hciHas: false };
    const quick = await site.searchPeople(q);
    s.quick = site.closest(q, quick);
    const words = site.plain(q).split(' ').filter(Boolean);
    const hci = await site.searchDeep(q, true).catch(function () { return []; });
    let all = site.merged(quick, hci);
    s.hciHas = hci.some(function (a) { return site.fits(words, site.plain(a.name).split(' ')); });
    if (s.hciHas) s.afterHci = site.closest(q, all);
    const more = await site.searchDeep(q, false).catch(function () { return null; });
    if (more) all = site.merged(all, more);
    s.final = site.closest(q, all);
    out.search[q] = s;
  }
  // the ORCID path: who it is
  const orcid = '0000-0002-8298-1097';
  out.orcid = await site.getJSON('https://api.openalex.org/authors/orcid:' + orcid +
      '?select=display_name,works_count,last_known_institutions,affiliations')
    .then(function (a) {
      const aff = site.instNames(a.last_known_institutions, a.affiliations);
      return { name: a.display_name || 'ORCID ' + orcid, sub: [aff, 'ORCID ' + orcid].filter(Boolean).join(' · ') };
    }).catch(function () { return { name: 'ORCID ' + orcid, sub: '' }; });
  out.orcidWorks = (await site.fetchWorks('orcid:' + orcid)).length;

  out.asked = asked.filter(function (u) { return u.indexOf('https://') === 0; });
  if (record) fs.writeFileSync(fixturesFile, JSON.stringify(fixtures));
  fs.writeFileSync(path.join(here, 'ScoringParity.json'), JSON.stringify(out));
  console.log('cases: ' + out.cases.map(function (c) {
    return c.name + ' (' + Object.keys(c.scores).length + ' scored, ' + c.matched + ' coloured)';
  }).join('; '));
  console.log('generated: ' + gen.join(', '));
  console.log('real generated: ' + realGen.join(', '));
}
main().catch(function (e) { console.error(e); process.exit(1); });
