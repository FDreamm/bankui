// ============================================================
//  lib/nui.ts
//  Thin NUI bridge for the bank UI.
//
//  * isEnvBrowser()  -> true when running in a normal browser (dev),
//                       false when embedded in CEF (in-game).
//  * fetchNui()      -> POST to the FiveM NUI callback; in the browser
//                       it resolves to an optional mock instead.
//  * useNuiEvent()   -> subscribe to SendNUIMessage({ action, data }).
// ============================================================

import { useEffect, useRef } from "react"

// In CEF the page is served from nui://; window.invokeNative exists there.
export const isEnvBrowser = (): boolean =>
  typeof window !== "undefined" && !(window as any).invokeNative

// The resource name is injected by FiveM as GetParentResourceName equivalent.
// We fall back to "bankui" for safety.
const getResourceName = (): string => {
  if (typeof (window as any).GetParentResourceName === "function") {
    return (window as any).GetParentResourceName()
  }
  return "bankui"
}

/**
 * POST data to a FiveM NUI callback registered with RegisterNUICallback.
 * In the browser (dev) it returns `mockResult` (or {}), so the UI keeps working.
 */
export async function fetchNui<T = any>(
  event: string,
  data?: unknown,
  mockResult?: T,
): Promise<T> {
  if (isEnvBrowser()) {
    return (mockResult ?? ({} as T))
  }

  const resource = getResourceName()
  const resp = await fetch(`https://${resource}/${event}`, {
    method: "POST",
    headers: { "Content-Type": "application/json; charset=UTF-8" },
    body: JSON.stringify(data ?? {}),
  })

  return (await resp.json()) as T
}

type NuiHandler = (data: any) => void

/**
 * Subscribe to a SendNUIMessage action from the Lua client.
 * Example: useNuiEvent("bootstrap", (data) => setState(data))
 */
export function useNuiEvent(action: string, handler: NuiHandler) {
  const saved = useRef<NuiHandler>(handler)
  saved.current = handler

  useEffect(() => {
    const listener = (event: MessageEvent) => {
      const { action: act, data } = event.data ?? {}
      if (act === action) saved.current(data)
    }
    window.addEventListener("message", listener)
    return () => window.removeEventListener("message", listener)
  }, [action])
}
