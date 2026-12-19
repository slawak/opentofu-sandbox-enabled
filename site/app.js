'use strict';
const byId = id => document.getElementById(id);
const select = byId('release');
const params = new URLSearchParams(location.search);
const command = byId('command');
const versionNames = {azurerm: 'AzureRM', random: 'Random', null: 'Null', local: 'Local'};
const channelNames = {hpc: 'HPC', upstream: 'Upstream', custom: 'Custom', archive: 'Archive'};
let cli = params.get('cli') === 'terraform' ? 'terraform' : 'tofu';
let catalog = [];
let tag = '';
let copyTimer;

function commands() {
  for (const id of ['terraform', 'tofu']) {
    byId(id).setAttribute('aria-pressed', String(id === cli));
  }
  const lines = [
    'url=https://slawak.github.io/opentofu-sandbox-enabled/install.sh',
    'setup=$(mktemp ./.provider-setup.XXXXXXXX) &&',
    'curl -fsSL "$url" -o "$setup" &&',
    'TF_CLI_CONFIG_FILE=$(' + (tag ? 'RELEASE_TAG=' + tag + ' ' : '') + 'bash "$setup") &&',
    'rm -f -- "$setup" &&',
    'export TF_CLI_CONFIG_FILE &&',
    cli === 'tofu' ? 'tofu validate -no-tests' : 'terraform validate'
  ];
  command.replaceChildren();
  lines.forEach((line, i) => {
    const node = document.createElement(i === lines.length - 1 ? 'span' : 'bdi');
    node.textContent = line;
    if (i) command.append('\n');
    command.append(node);
  });
  const link = new URL('./', location.href);
  if (tag) link.searchParams.set('release', tag);
  link.searchParams.set('cli', cli);
  byId('permalink').href = link.href;
  byId('copy').querySelector('span').textContent = 'Copy';
}

function selectBundle() {
  const bundle = catalog.find(item => item.tag === select.value);
  if (!bundle || !/^(?:hpc|upstream|custom|archive)-[a-f0-9]{16}(?:-[0-9]+)?$/.test(bundle.tag)) return;
  tag = bundle.tag;
  for (const key of ['amd64', 'arm64', 'url', 'checksums', 'manifest']) {
    byId(key).href = bundle[key];
  }
  const versions = byId('versions');
  versions.replaceChildren();
  for (const [source, version] of Object.entries(bundle.providers)) {
    const name = source.split('/').pop();
    const row = document.createElement('div');
    row.title = source;
    const value = document.createElement('code');
    value.textContent = 'v' + version;
    row.append(versionNames[name] || source, value);
    versions.append(row);
  }
  commands();
}

function manualLink() {
  if (location.hash === '#manual') byId('manual').open = true;
}

for (const id of ['terraform', 'tofu']) {
  byId(id).onclick = () => { cli = id; commands(); };
}
byId('copy').onclick = async () => {
  const status = byId('copy').querySelector('span');
  clearTimeout(copyTimer);
  try {
    await navigator.clipboard.writeText(command.textContent);
    status.textContent = 'Copied';
  } catch {
    const range = document.createRange();
    range.selectNodeContents(command);
    getSelection().removeAllRanges();
    getSelection().addRange(range);
    status.textContent = 'Selected';
  }
  copyTimer = setTimeout(() => { status.textContent = 'Copy'; }, 2600);
};
select.onchange = selectBundle;
window.addEventListener('hashchange', manualLink);
manualLink();
commands();

async function loadReleases() {
  const response = await fetch('releases.json', {cache: 'no-cache'});
  if (!response.ok) throw new Error('Release index unavailable');
  const data = await response.json();
  catalog = data.releases;
  if (!catalog.length) throw new Error('No releases');
  select.replaceChildren();
  const requested = params.get('release') || data.latest;
  for (const item of catalog) {
    const name = (item.tag === data.latest ? 'Latest ' : '') + channelNames[item.channel];
    const azure = item.providers['hashicorp/azurerm'];
    const version = azure ? 'AzureRM ' + azure : item.published.slice(0, 10);
    const similar = catalog.filter(other => other.channel === item.channel &&
      other.providers['hashicorp/azurerm'] === azure);
    const label = name + ' · ' + version + (similar.length > 1 ? ' · ' + item.tag.slice(-6) : '');
    const option = new Option(label, item.tag);
    option.title = item.published.slice(0, 10) + ' · ' + item.tag + ' — ' +
      Object.entries(item.providers).map(([key,v]) => key.split('/')[1] + ' ' + v).join(', ');
    select.add(option);
  }
  select.disabled = false;
  if (requested && !catalog.some(item => item.tag === requested)) {
    select.add(new Option('Release unavailable — choose another', ''), 0);
    select.value = '';
    throw new Error('Unknown release');
  }
  select.value = requested || catalog[0].tag;
  selectBundle();
}
loadReleases().catch(() => {
  byId('versions').textContent = 'Check GitHub Releases for available versions.';
  if (params.has('release')) {
    command.textContent = 'Choose a published release to continue.';
    for (const id of ['copy', 'terraform', 'tofu']) byId(id).disabled = true;
    byId('amd64').parentNode.hidden = true;
    byId('amd64').parentNode.style.display = 'none';
    select.onchange = () => {
      if (select.value) location.search = '?release=' + encodeURIComponent(select.value) + '&cli=' + cli;
    };
  }
});
