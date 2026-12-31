'use strict'
// Build one HTML page per Markdown document. No remote fetch at build time.
const fs = require('node:fs')
const path = require('node:path')
const assert = require('node:assert/strict')
const { marked } = require('marked')
const root = path.resolve(__dirname, '..')
const pages = ['README', 'architecture', 'manifest', 'runtime', 'calls', 'deepseek', 'compatibility']
const files = {
  README: 'index.html',
  architecture: 'architecture.html',
  manifest: 'manifest.html',
  runtime: 'runtime.html',
  calls: 'calls.html',
  deepseek: 'deepseek.html',
  compatibility: 'compatibility.html',
}
const groups = {
  README: '开始',
  architecture: '开始',
  manifest: '接口参考',
  runtime: '接口参考',
  calls: '接口参考',
  deepseek: '集成与发布',
  compatibility: '集成与发布',
}
const sources = new Set()
let exampleCount = 0

function escapeHtml(value) {
  return String(value).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]))
}

// Search snippets are plain text; code blocks are intentionally left out.
function htmlToText(html) {
  return html
    .replace(/<pre[^>]*>[\s\S]*?<\/pre>/g, ' ')
    .replace(/<div class="bar">[\s\S]*?<\/div>/g, ' ')
    .replace(/<div class="kicker">[\s\S]*?<\/div>/g, ' ')
    .replace(/<[^>]+>/g, ' ')
    .replace(/&nbsp;/g, ' ')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/&amp;/g, '&')
    .replace(/\s+/g, ' ')
    .trim()
}

const docs = pages.map((id, index) => {
  const md = fs.readFileSync(path.join(root, id + '.md'), 'utf8')
  const title = md.match(/^# (.+)$/m)[1]
  const label = id === 'README' ? '首次接入' : title

  let sub = 0
  const tokens = marked.lexer(md)
  for (const token of tokens) {
    if (token.type !== 'code' || token.lang !== 'json') continue
    const json = JSON.parse(token.text)
    const example = ({ README: 'image-search', calls: json.kind ? 'call' : 'ok' })[id]
    if (example) assert.deepEqual(json, require('../examples/' + example + '.json'))
    exampleCount++
  }

  const body = marked.parser(tokens)
    .replace(/href="([^"]+)"/g, (_, uri) => {
      if (/^https:\/\//.test(uri)) return 'rel="noreferrer" href="' + uri + '"'
      if (uri.endsWith('.md')) {
        const target = uri.slice(0, -3)
        assert(pages.includes(target))
        return 'href="' + files[target] + '"'
      }
      assert(fs.statSync(path.join(root, uri)).isFile())
      sources.add(uri)
      return 'href="' + uri + '"'
    })
    .replace(/<h2>/g, () => '<h2 id="' + id + '-' + ++sub + '">')
    .replaceAll('<table>', '<div class="grid"><table>').replaceAll('</table>', '</table></div>')
    .replace(/<pre><code class="language-(\w+)">/g, (_, lang) =>
      '<div class="bar"><span>' + lang + '</span><button type="button">复制</button></div><pre><code>')

  return { id, index, title, label, group: groups[id], file: files[id], body }
})

function navHtml(currentId) {
  const out = []
  let lastGroup = null
  for (const doc of docs) {
    if (doc.group !== lastGroup) {
      out.push('<small>' + doc.group + '</small>')
      lastGroup = doc.group
    }
    const active = doc.id === currentId
    out.push('<a href="' + doc.file + '" data-doc="' + doc.id + '"' + (active ? ' class="is-active" aria-current="page"' : '') + '>' + doc.label + '</a>')
  }
  return out.join('')
}

function paginationHtml(index) {
  const prev = docs[index - 1]
  const next = docs[index + 1]
  const classes = ['pagination-nav']
  if (!prev) classes.push('is-first')
  if (!next) classes.push('is-last')
  let out = '<nav class="' + classes.join(' ') + '" aria-label="文档翻页">'
  if (prev) {
    out += '<a class="pagination-nav__link pagination-nav__link--prev" href="' + prev.file + '"><span class="pagination-nav__sublabel">上一页</span><span class="pagination-nav__label">' + escapeHtml(prev.title) + '</span></a>'
  }
  if (next) {
    out += '<a class="pagination-nav__link pagination-nav__link--next" href="' + next.file + '"><span class="pagination-nav__sublabel">下一页</span><span class="pagination-nav__label">' + escapeHtml(next.title) + '</span></a>'
  }
  return out + '</nav>'
}

const searchIndex = []
for (const doc of docs) {
  const headings = [...doc.body.matchAll(/<h2 id="([^"]+)">([\s\S]*?)<\/h2>/g)]
  const firstHeading = headings[0] ? headings[0].index : doc.body.length
  searchIndex.push({
    id: doc.id,
    title: doc.title,
    parent: '开始',
    file: doc.file,
    text: htmlToText(doc.body.slice(0, firstHeading)),
  })
  headings.forEach((match, i) => {
    const next = headings[i + 1]
    const textStart = match.index + match[0].length
    const textEnd = next ? next.index : doc.body.length
    searchIndex.push({
      id: match[1],
      title: htmlToText(match[2]),
      parent: doc.title,
      file: doc.file,
      text: htmlToText(doc.body.slice(textStart, textEnd)),
    })
  })
}

const template = fs.readFileSync(path.join(__dirname, 'layout.html'), 'utf8')
for (const doc of docs) {
  const section = '<section id="' + doc.id + '"><div class="kicker">DSEasy &nbsp; / &nbsp; ' + escapeHtml(doc.label) + '</div>' +
    doc.body + paginationHtml(doc.index) + '</section>'
  const html = template
    .replace('<!--title-->', escapeHtml(doc.title))
    .replace('<!--nav-->', () => navHtml(doc.id))
    .replace('<!--body-->', () => section)
  fs.writeFileSync(path.join(root, doc.file), html)
}

const searchJs = 'window.DSEASY_SEARCH_INDEX = ' +
  JSON.stringify(searchIndex).replace(/</g, '\\u003c') + ';\n'
fs.writeFileSync(path.join(root, 'search-index.js'), searchJs)

console.log('PASS ' + docs.length + ' pages, ' + exampleCount + ' JSON blocks, ' + sources.size + ' linked files, ' + searchIndex.length + ' search entries')
