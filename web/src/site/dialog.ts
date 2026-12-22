/**
 * The model step: the page shows the exact prompt, one tap copies it, the visitor pastes the reply of a chatbot
 * of their own. Icon-only like the rest of the chrome; labels and tips come from the locale catalog.
 */
import { label } from '../lib/i18n'
import { icon } from '../lib/icons'
import './dialog.css'

/** Resolves with the parsed reply; null when the visitor closed the dialog. */
export function askChatbot<T>(prompt: string, parse: (reply: string) => T): Promise<T | null> {
  const box = document.createElement('dialog')
  box.id = 'chatbot'
  box.className = 'chatbot'
  const button = (id: string, name: string, svg: string, primary = false) =>
    `<button id="${id}" type="button" class="icon-btn${primary ? ' primary' : ''}" data-label="${name}" aria-label="${label(name)}">${svg}</button>`
  box.innerHTML = `
    <div class="chatbot-row">${button('chatbot-copy', 'copyPrompt', COPY, true)}<span class="chatbot-flow" aria-hidden="true">${COPY}${ARROW}${CHAT}${ARROW}${PASTE}</span><span class="grow"></span>${button('chatbot-close', 'cancel', icon('x'))}</div>
    <textarea id="chatbot-prompt" readonly rows="6" dir="auto" data-label="promptText" aria-label="${label('promptText')}"></textarea>
    <textarea id="chatbot-reply" rows="6" dir="auto" data-label="pasteReply" aria-label="${label('pasteReply')}" placeholder='{ … }'></textarea>
    <div class="chatbot-row">${button('chatbot-paste', 'pasteReply', PASTE)}<span id="chatbot-error" class="chatbot-error" role="alert"></span><span class="grow"></span>${button('chatbot-apply', 'applyReply', icon('approve'), true)}</div>`
  document.body.append(box)
  const el = <E extends HTMLElement>(id: string) => box.querySelector(`#${id}`) as E
  const shown = el<HTMLTextAreaElement>('chatbot-prompt')
  const reply = el<HTMLTextAreaElement>('chatbot-reply')
  shown.value = prompt
  box.showModal()
  return new Promise((resolve) => {
    let result: T | null = null
    box.addEventListener('close', () => {
      box.remove()
      resolve(result)
    })
    el('chatbot-close').addEventListener('click', () => {
      box.close()
    })
    el('chatbot-copy').addEventListener('click', () => {
      const done = () => {
        el('chatbot-copy').innerHTML = icon('approve')
        setTimeout(() => (el('chatbot-copy').innerHTML = COPY), 1500)
      }
      navigator.clipboard.writeText(prompt).then(done, () => {
        shown.select()
      })
    })
    el('chatbot-paste').addEventListener('click', () => {
      navigator.clipboard.readText().then(
        (text) => (reply.value = text),
        () => {
          reply.focus()
        },
      )
    })
    el('chatbot-apply').addEventListener('click', () => {
      try {
        result = parse(reply.value)
        box.close()
      } catch {
        el('chatbot-error').textContent = label('badReply')
      }
    })
  })
}

const svg = (d: string) =>
  `<svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${d}</svg>`
const COPY = svg('<rect x="9" y="9" width="12" height="12" rx="2"/><path d="M5 15V5a2 2 0 0 1 2-2h10"/>')
const PASTE = svg('<rect x="5" y="4" width="14" height="17" rx="2"/><path d="M9 4V3h6v1M12 9v7m-3-3 3 3 3-3"/>')
const CHAT = svg('<path d="M21 12a8 8 0 0 1-11.6 7.1L4 20l1-4.6A8 8 0 1 1 21 12Z"/>')
const ARROW = svg('<path d="M5 12h14m-5-5 5 5-5 5"/>')
