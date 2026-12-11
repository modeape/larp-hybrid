const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const { test } = require('node:test');

const workflow = '.github/workflows/pr-guardrails.yml';
const script = execFileSync('ruby', ['-ryaml', '-e', `
  steps = YAML.load_file(ARGV.fetch(0)).fetch("jobs").fetch("pr-guardrails").fetch("steps")
  print steps.find { |step| step["uses"].to_s.start_with?("actions/github-script@") }.fetch("with").fetch("script")
`, workflow], { encoding: 'utf8' });
const runGuardrails = new Function('context', 'github', 'return (async () => {\n' + script + '\n})();');

async function classify(files, changedFiles = files.length, baseRef = 'main') {
  const result = { added: [] };
  const context = {
    repo: { owner: 'owner', repo: 'repo' },
    payload: {
      repository: { id: 2 },
      workflow_run: { pull_requests: [{ number: 1, base: { repo: { id: 2 } } }] },
    },
  };
  const pr = { number: 1, base: { ref: baseRef }, changed_files: changedFiles };
  const pulls = { get: async () => ({ data: pr }), listFiles() {} };
  const issues = {
    listComments() {},
    addLabels: async ({ labels }) => { result.added = labels; },
    removeLabel: async ({ name }) => { result.removed = name; },
    createComment: async ({ body }) => { result.summary = body; },
  };
  await runGuardrails(context, {
    rest: { pulls, issues },
    paginate: async endpoint => endpoint === pulls.listFiles ? files : [],
  });
  return result;
}

const cache = 'crates/larp-gpu/src/shader_cache.rs';
for (const [name, file, affectsCache] of [
  ['GPU shader cache implementation', { filename: cache }, true],
  ['implementation renamed away', { filename: 'moved.rs', previous_filename: cache }, true],
  ['shader translator', { filename: 'crates/larp-shader/src/lib.rs' }, true],
  ['replacement shader', { filename: 'shaders/replace/example.hlsl' }, true],
  ['similarly named GPU file', { filename: cache + '.bak' }, false],
]) {
  test(name, async () => {
    const { added, removed, summary } = await classify([file]);
    assert.deepEqual(added, [affectsCache ? 'cache:shader-change' : 'cache:none']);
    assert.equal(removed, affectsCache ? 'cache:none' : 'cache:shader-change');
    assert.match(summary, affectsCache ? /\*\*PARTIAL or FULL\*\*/ : /`NONE`/);
  });
}

test('incomplete file list leaves unknown cache impact for review', async () => {
  const { added, removed, summary } = await classify([{ filename: 'README.md' }], 2);
  assert.deepEqual(added, []);
  assert.equal(removed, 'cache:none');
  assert.match(summary, /classify the cache impact manually/);
});

test('a known shader change is sufficient even if more files are missing', async () => {
  const { added, removed, summary } = await classify([{ filename: cache }], 2);
  assert.deepEqual(added, ['cache:shader-change']);
  assert.equal(removed, 'cache:none');
  assert.match(summary, /\*\*PARTIAL or FULL\*\*/);
});

for (const [name, protectedPath, expectedGate] of [
  ['pipeline blobs', 'crates/larp-gpu/src/pipeline/blobs.rs', '**Review gate:**'],
  ['GitHub configuration', '.github/workflows/ci.yml', '**Security gate:**'],
]) {
  test(name + ' requires admin review when renamed away', async () => {
    const { summary } = await classify([{ previous_filename: protectedPath, filename: 'moved.txt' }]);
    assert.ok(summary.includes(expectedGate));
  });
}

test('a file renamed out of linux keeps the linux-proton label', async () => {
  const { added } = await classify([{ filename: 'scripts/setup.sh', previous_filename: 'linux/setup.sh' }]);
  assert.ok(added.includes('linux-proton'));
});

for (const filename of ['linux/run.sh', 'flake.nix', 'flake.lock', 'devenv.nix', 'devenv.yaml', 'devenv.lock', '.envrc', 'docs/linux.md']) {
  test(filename + ' gets the linux-proton label', async () => {
    const { added } = await classify([{ filename }]);
    assert.ok(added.includes('linux-proton'));
  });
}

for (const filename of ['docs/linux.md.bak', 'docs/faq.md', 'tools/flake.nix', 'README.md']) {
  test(filename + ' does not get the linux-proton label', async () => {
    const { added } = await classify([{ filename }]);
    assert.ok(!added.includes('linux-proton'));
  });
}

test('the linux-proton label goes by path, not by base branch', async () => {
  const { added } = await classify([{ filename: 'README.md' }], 1, 'linux-test');
  assert.ok(!added.includes('linux-proton'));
});

test('an incomplete file list requires both admin reviews for unreported paths', async () => {
  const changes = [
    { filename: 'README.md' },
    { filename: 'crates/larp-gpu/src/pipeline/blobs.rs' },
    { filename: '.github/workflows/ci.yml' },
  ];
  const { summary } = await classify(changes.slice(0, 1), changes.length);
  assert.match(summary, /\*\*Review gate:\*\*.*admin review.*pipeline\/blobs/);
  assert.match(summary, /\*\*Security gate:\*\*.*admin review.*\.github\//);
});
