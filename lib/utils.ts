import { clsx, type ClassValue } from 'clsx'
import { twMerge } from 'tailwind-merge'

export function cn(...inputs: ClassValue[]) {
  return twMerge(clsx(inputs))
}

/**
 * Normalize a TIMESTAMP / DATETIME / DATE value (as it comes back from the
 * Lua bootstrap) into a `YYYY-MM-DD` string. The catch: oxmysql returns date
 * columns as native JS Date instances by default — so the previous
 * `(value || "").slice(0,10)` blew up with "slice is not a function" the
 * moment a freshly-inserted row reached the UI. Accept strings, Dates and
 * nullish; return `""` for anything we can't read.
 */
export function toDateOnly(value: unknown): string {
  if (value == null) return ''
  if (value instanceof Date) {
    if (Number.isNaN(value.getTime())) return ''
    return value.toISOString().slice(0, 10)
  }
  if (typeof value === 'string') return value.slice(0, 10)
  if (typeof value === 'number') {
    const d = new Date(value)
    return Number.isNaN(d.getTime()) ? '' : d.toISOString().slice(0, 10)
  }
  return ''
}

/**
 * Same idea but returns a human-readable "YYYY-MM-DD HH:MM" suitable for the
 * transaction history line. Strings are returned mostly as-is (trimmed to 16
 * chars so seconds are dropped); Dates are formatted in LOCAL time so the row
 * matches the player's clock instead of UTC.
 */
export function toDisplayDateTime(value: unknown): string {
  if (value == null) return ''
  if (value instanceof Date) {
    if (Number.isNaN(value.getTime())) return ''
    const pad = (n: number) => n.toString().padStart(2, '0')
    return `${value.getFullYear()}-${pad(value.getMonth() + 1)}-${pad(value.getDate())} ${pad(value.getHours())}:${pad(value.getMinutes())}`
  }
  if (typeof value === 'string') return value.slice(0, 16).replace('T', ' ')
  return ''
}

/**
 * Copy text to the clipboard with a fallback for FiveM's CEF — the nui://
 * scheme isn't allowed to call the async Clipboard API ("NotAllowedError:
 * The Clipboard API has been blocked because of a permissions policy"), so
 * we fall back to a hidden textarea + document.execCommand('copy'), which is
 * deprecated but still works in CEF (and in any older browser).
 * Returns true on success.
 */
export async function copyText(value: string): Promise<boolean> {
  try {
    if (navigator.clipboard && window.isSecureContext) {
      await navigator.clipboard.writeText(value)
      return true
    }
  } catch {
    // fall through to the legacy path
  }
  try {
    const ta = document.createElement('textarea')
    ta.value = value
    ta.setAttribute('readonly', '')
    ta.style.position = 'fixed'
    ta.style.top = '-1000px'
    ta.style.left = '-1000px'
    ta.style.opacity = '0'
    document.body.appendChild(ta)
    ta.select()
    ta.setSelectionRange(0, value.length)
    const ok = document.execCommand('copy')
    document.body.removeChild(ta)
    return ok
  } catch {
    return false
  }
}
