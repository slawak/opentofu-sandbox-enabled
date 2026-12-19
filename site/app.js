'use strict';

const byId = id => document.getElementById(id);
const select = byId('release');
const params = new URLSearchParams(location.search);
const command = byId('command');
const names = {azurerm: 'AzureRM', random: 'Random', null: 'Null', local: 'Local'};
const channels = {pinned: 'Pinned', upstream: 'Upstream', custom: 'Custom', archive: 'Archive'};
const providerName = source => Object.hasOwn(names, source.split('/')[1]) ? names[source.split('/')[1]] : source;
let cli = params.get('cli') === 'terraform' ? 'terraform' : 'tofu';
let catalog = [];
let tag = '';
let source = '';
let version = '';
let copyTimer;

function commands() {
  for (const id of ['terraform', 'tofu']) {
    byId(id).setAttribute('aria-pressed', String(id === cli));
  }
  byId('target').textContent = source ? 'Install ' + providerName(source) + ' v' + version : 'Install the full bundle';
  const env = tag ? ['RELEASE_TAG=' + tag] : [];
  if (source) env.push('PROVIDER=' + source.split('/')[1], 'PROVIDER_VERSION=' + version);
  const lines = [
    'url=https://slawak.github.io/opentofu-sandbox-enabled/install.sh',
    'setup=$(mktemp ./.provider-setup.XXXXXXXX) &&',
    'curl -fsSL "$url" -o "$setup" &&',
    'TF_CLI_CONFIG_FILE=$(' + [...env, 'bash "$setup"'].join(' ') + ') &&',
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
  if (source) link.searchParams.set('provider', source.split('/')[1]);
  link.searchParams.set('cli', cli);
  byId('permalink').href = link.href;
  byId('copy').querySelector('span').textContent = 'Copy';
}

function activate(item, provider = '') {
  tag = item.tag;
  source = provider;
  version = source ? item.providers[source] : '';
  for (const key of ['url', 'checksums', 'manifest']) byId(key).href = item[key];
  byId('singles').hidden = !source;
  byId('bundles').hidden = !!source;
  byId('bundle').setAttribute('aria-pressed', String(!source));
  byId('individual').setAttribute('aria-pressed', String(!!source));
  commands();
}

function selectBundle() {
  const bundle = catalog.find(item => item.tag === select.value);
  for (const key of ['amd64', 'arm64']) byId(key).href = bundle[key];
  const versions = byId('versions');
  versions.replaceChildren();
  for (const [provider, pin] of Object.entries(bundle.providers)) {
    const row = document.createElement('div');
    row.title = provider;
    const value = document.createElement('code');
    value.textContent = 'v' + pin;
    row.append(providerName(provider), value);
    versions.append(row);
  }
  activate(bundle);
}

// Choose versions independently. Prefer the pinned build when a version occurs
// in multiple releases, while honoring an explicitly linked release.
function addProvider(provider, releases, selected) {
  const row = document.createElement('div');
  row.className = 'provider';
  const label = document.createElement('label');
  label.title = provider;
  const radio = document.createElement('input');
  radio.type = 'radio';
  radio.name = 'provider';
  radio.value = provider;
  radio.checked = selected;
  label.append(radio, providerName(provider));
  const picker = document.createElement('select');
  picker.setAttribute('aria-label', providerName(provider) + ' version');
  const choices = new Map();
  for (const item of releases) {
    const pin = item.providers[provider];
    if (!choices.has(pin)) choices.set(pin, item);
  }
  for (const [pin, item] of choices) {
    const option = new Option('v' + pin, pin);
    option.title = channels[item.channel] + ' · ' + item.tag;
    picker.add(option);
  }
  const links = ['amd64', 'arm64'].map(arch => {
    const link = document.createElement('a');
    link.textContent = '↓ ' + arch.toUpperCase();
    link.onclick = () => radio.click();
    return link;
  });
  function update() {
    const item = choices.get(picker.value);
    for (const [i, arch] of ['amd64', 'arm64'].entries()) {
      links[i].href = item.downloads[provider][arch];
      links[i].setAttribute('aria-label', 'Download ' + providerName(provider) +
        ' ' + picker.value + ' for Linux ' + arch.toUpperCase());
    }
    if (radio.checked) activate(item, provider);
  }
  radio.onchange = update;
  picker.onchange = () => { radio.checked = true; update(); };
  row.append(label, picker, ...links);
  byId('providers').append(row);
  update();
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
byId('bundle').onclick = selectBundle;
byId('individual').onclick = () => byId('providers').querySelector('input:checked').onchange();
window.addEventListener('hashchange', manualLink);
manualLink();

async function loadReleases() {
  const response = await fetch('releases.json', {cache: 'no-cache'});
  if (!response.ok) throw new Error('Release index unavailable');
  const data = await response.json();
  // Only release data with a known tag format and safe shell arguments may
  // appear in a copyable command. Never interpolate query parameters directly.
  catalog = data.releases.filter(item =>
    /^(?:(?:pinned|upstream|archive)-[a-f0-9]{16}|custom-[a-f0-9]{16}-[0-9]+)$/.test(item.tag) &&
    Object.entries(item.providers).every(([key, pin]) =>
      /^[a-z0-9-]+\/[a-z0-9][a-z0-9-]*$/.test(key) && /^[0-9]+\.[0-9]+\.[0-9]+$/.test(pin)));
  if (!catalog.length) throw new Error('No releases');
  const primary = catalog.find(item => item.tag === data.latest) || catalog[0];
  const requested = params.get('release');
  let chosen = requested ? catalog.find(item => item.tag === requested) : primary;
  // Keep old setup links working after a channel is renamed to archive.
  if (!chosen && /^[a-z]+-[a-f0-9]{16}$/.test(requested)) {
    chosen = catalog.find(item => item.tag === 'archive-' + requested.split('-')[1]);
  }
  if (!chosen) throw new Error('Unknown release');
  select.replaceChildren();
  const order = [primary, ...catalog.filter(item => item !== primary)];
  for (const item of order) {
    const name = (item.tag === data.latest ? 'Default · ' : '') + channels[item.channel];
    const label = name + ' · ' + item.published.slice(0, 10) + ' · ' + item.tag.slice(-6);
    const option = new Option(label, item.tag);
    option.title = Object.entries(item.providers).map(([key,v]) => providerName(key) + ' ' + v).join(', ');
    select.add(option);
  }
  select.value = chosen.tag;
  select.disabled = false;
  const providers = [...new Set(order.flatMap(item => Object.keys(item.providers)
    .filter(key => item.downloads?.[key])))];
  const wanted = params.get('provider');
  const first = wanted ? providers.find(key => key.split('/')[1] === wanted) : providers[0];
  if (wanted && (!first || (requested && !chosen.downloads?.[first]))) {
    throw new Error('Unknown provider for this release');
  }
  for (const provider of providers) {
    const choices = order.filter(item => item.downloads?.[provider]);
    const exact = provider === first && requested && wanted ? chosen : null;
    addProvider(provider, exact ? [exact, ...choices] : choices, provider === first);
  }
  byId('modes').hidden = !providers.length;
  if (!providers.length || (requested && !wanted)) selectBundle();
}
loadReleases().catch(() => {
  if (!params.has('release') && !params.has('provider')) {
    commands();
    byId('versions').textContent = 'Check GitHub Releases for available versions.';
    return;
  }
  byId('modes').hidden = byId('singles').hidden = byId('bundles').hidden = true;
  byId('target').textContent = 'Setup unavailable';
  command.textContent = 'This selection is unavailable. Check the release and provider versions.';
  for (const id of ['copy', 'terraform', 'tofu']) byId(id).disabled = true;
  const reset = document.createElement('a');
  reset.href = './';
  reset.textContent = 'Choose a different provider or release';
  byId('bundles').after(reset);
});
