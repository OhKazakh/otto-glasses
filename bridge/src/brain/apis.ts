// The APIs `bun run brain` offers. All speak OpenAI's chat completions format, so api.ts serves
// every one of them. Add a line here to add another.
export interface Api {
  label: string
  url: string // '' = the user gives it
  keyless?: boolean // a model on your own machine
  ownUrl?: boolean // OTTO_URL_<NAME> may change the address
}

export const APIS: Record<string, Api> = {
  openai: { label: 'OpenAI API key', url: 'https://api.openai.com/v1' },
  anthropic: { label: 'Anthropic API key (Claude)', url: 'https://api.anthropic.com/v1' },
  gemini: { label: 'Google Gemini API key', url: 'https://generativelanguage.googleapis.com/v1beta/openai' },
  openrouter: { label: 'OpenRouter (one key, many models)', url: 'https://openrouter.ai/api/v1' },
  xai: { label: 'xAI API key (Grok)', url: 'https://api.x.ai/v1' },
  mistral: { label: 'Mistral API key', url: 'https://api.mistral.ai/v1' },
  groq: { label: 'Groq API key', url: 'https://api.groq.com/openai/v1' },
  deepseek: { label: 'DeepSeek API key', url: 'https://api.deepseek.com/v1' },
  ollama: { label: 'Ollama, a model on this Mac', url: 'http://127.0.0.1:11434/v1', keyless: true, ownUrl: true },
  lmstudio: { label: 'LM Studio, a model on this Mac', url: 'http://127.0.0.1:1234/v1', keyless: true, ownUrl: true },
  custom: { label: 'Any other OpenAI-compatible API', url: '', keyless: true, ownUrl: true },
}

// The key, photos and memory go to this address: encrypted, or not off this machine or your tailnet.
export function safeUrl(url: string): boolean {
  try {
    const u = new URL(url)
    if (u.protocol === 'https:') return true
    const h = u.hostname
    return u.protocol === 'http:' && (h === 'localhost' || h === '127.0.0.1' || h === '[::1]' || h.endsWith('.ts.net') || /^100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.\d+\.\d+$/.test(h))
  } catch {
    return false
  }
}

export function apiHeaders(name: string, key?: string): Record<string, string> {
  if (!key) return {}
  const headers: Record<string, string> = { authorization: `Bearer ${key}` }
  // Anthropic's model list wants its own headers.
  if (name === 'anthropic') Object.assign(headers, { 'x-api-key': key, 'anthropic-version': '2023-06-01' })
  return headers
}
