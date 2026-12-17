const repo = 'splitwireml/atlas-shift'
const latest = 'https://github.com/' + repo + '/releases/latest'
const el = id => document.getElementById(id)

const previews = {
  still: 'Shift menu showing 18 minutes still and today’s activity',
  nudged: 'Time to shift reminder after 30 minutes of stillness',
  light: 'Shift menu and activity summary in light mode',
}
const controls = document.querySelectorAll('[data-preview]')
for (const button of controls) {
  button.addEventListener('click', () => {
    const name = button.dataset.preview
    el('preview').src = './assets/' + name + '.png'
    el('preview').alt = previews[name]
    for (const item of controls) item.setAttribute('aria-pressed', item === button)
  })
}
document.querySelector('figcaption').hidden = false

function showInstallMethod() {
  if (location.hash === '#brew') el('brew').open = true
}
window.addEventListener('hashchange', showInstallMethod)
document.querySelector('a[href="#brew"]').addEventListener('click', showInstallMethod)
showInstallMethod()
const copy = el('copy')
copy.hidden = false
copy.addEventListener('click', async () => {
  const code = document.querySelector('code')
  try {
    await navigator.clipboard.writeText(code.textContent)
    copy.textContent = 'Copied'
  } catch {
    window.getSelection().selectAllChildren(code)
    copy.textContent = 'Press ⌘C'
  }
  setTimeout(() => { copy.textContent = 'Copy' }, 2200)
})

// Build links from a fixed repository, a validated tag and known filenames.
// The stable GitHub links in the HTML work without the API or JavaScript.
async function resolveDownload() {
  const response = await fetch('https://api.github.com/repos/' + repo + '/releases/latest', {
    credentials: 'omit', referrerPolicy: 'no-referrer',
  })
  if (!response.ok) return
  const release = await response.json()
  const tag = release.tag_name
  if (!/^v\d+\.\d+\.\d+$/.test(tag) || release.draft || release.prerelease) return
  const base = 'https://github.com/' + repo + '/releases/download/' + tag + '/'
  const asset = name => release.assets.find(file =>
    file.name === name && file.browser_download_url === base + name && file.size > 0)
  const dmg = asset('Atlas-Shift.dmg')
  const zip = asset('Atlas-Shift-' + tag.slice(1) + '-macos.zip')
  const preferred = dmg || zip
  el('version').textContent = tag
  el('download').href = preferred?.browser_download_url || latest
  el('dmg').hidden = !dmg
  if (dmg) el('dmg-link').href = dmg.browser_download_url
  el('zip').hidden = !zip
  if (zip) {
    el('zip-link').href = zip.browser_download_url
    el('zip-link').textContent = 'Download the macOS ZIP'
    if (!dmg) el('zip').open = true
  }
  if (preferred) el('size').textContent = '  ·  ' + Math.round(preferred.size / 1e6) + ' MB'
  else el('download').querySelector('span').textContent = 'View releases'
}
resolveDownload().catch(() => { /* Keep the static links when GitHub is unavailable. */ })
