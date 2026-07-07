"use client"

import { useEffect, useState } from "react"
import { X, CreditCard } from "lucide-react"
import { TopNavigation } from "@/components/bank/top-navigation"
import { PersonalDashboard } from "@/components/bank/personal-dashboard"
import { BusinessDashboard } from "@/components/bank/business-dashboard"
import { InvoicesDashboard } from "@/components/bank/invoices-dashboard"
import { SendInvoiceModal } from "@/components/bank/send-invoice-modal"
import { SettingsProvider, useSettings } from "@/components/bank/settings-context"
import { BankDataProvider, useBankData } from "@/components/bank/bank-data-context"
import { Button } from "@/components/ui/button"

export type TabType = "personal" | "business" | "invoices"

// Bank window dimensions per layout size. The player picks this in Ayarlar
// → Yerleşim Boyutu and it takes effect immediately — small for streamer-
// style overlays, large for laptops where the panel would otherwise feel
// cramped. Both axes are tied so the panel keeps its aspect.
const SIZE_CLASSES: Record<"small" | "medium" | "large", string> = {
  small: "h-[52%] w-[52%]",
  medium: "h-[68%] w-[68%]",
  large: "h-[88%] w-[88%]",
}

// ATM mode uses a fixed compact size — the screen is meant to look like an
// ATM terminal, not a full bank dashboard. Tall + narrow so it fits naturally
// over the ATM prop without burying the world behind it.
const ATM_SIZE_CLASS = "h-[78%] w-[42%]"

function BankShell() {
  const [activeTab, setActiveTab] = useState<TabType>("personal")
  const { visible, mode, close, intent } = useBankData()
  const { layoutSettings } = useSettings()

  // /faturakes intent'i geldiğinde kurumsal sekmeye geç. invoice-only modunda
  // sekme zaten render edilmiyor; bu yine de zararsız.
  useEffect(() => {
    if (intent === "invoice-create-business") setActiveTab("business")
  }, [intent])

  // In-game the UI stays mounted but hidden until the Lua client opens it.
  if (!visible) return null

  // invoice-only: arka kart yok, sadece Fatura Kes modalı görünür. Modal
  // kapanınca NUI panelini de kapatıyoruz çünkü altında gösterilecek bir UI
  // yok.
  if (mode === "invoice-only") {
    return <SendInvoiceModal onClose={close} />
  }

  // Outer wrapper covers the viewport invisibly so we can center the bank in
  // the middle. `pointer-events-none` lets the player click on the game world
  // outside the bank panel; the panel itself re-enables clicks with
  // `pointer-events-auto`. The body in globals.css is transparent so the game
  // shows through around the centered window.
  const isAtm = mode === "atm"
  const sizeClass = isAtm
    ? ATM_SIZE_CLASS
    : (SIZE_CLASSES[layoutSettings.size] ?? SIZE_CLASSES.medium)

  return (
    <div className="fixed inset-0 flex items-center justify-center pointer-events-none">
      <div className={`bank-root pointer-events-auto flex ${sizeClass} flex-col overflow-hidden rounded-2xl border border-border shadow-2xl`}>
        {isAtm ? (
          // Slim ATM header: a single labelled bar with a close button. No
          // tabs, no settings — the ATM screen is intentionally minimal.
          <header className="flex items-center justify-between border-b border-border bg-card px-6 py-3">
            <div className="flex items-center gap-2">
              <CreditCard className="h-5 w-5 text-primary" />
              <span className="text-sm font-semibold tracking-wide text-foreground">ATM</span>
            </div>
            <Button variant="ghost" size="sm" className="h-8 w-8 p-0" onClick={close}>
              <X className="h-4 w-4" />
            </Button>
          </header>
        ) : (
          <TopNavigation activeTab={activeTab} setActiveTab={setActiveTab} />
        )}
        <main className="flex-1 overflow-auto p-6">
          {isAtm ? (
            <PersonalDashboard atmMode />
          ) : (
            <>
              {activeTab === "personal" && <PersonalDashboard />}
              {activeTab === "business" && <BusinessDashboard />}
              {activeTab === "invoices" && <InvoicesDashboard />}
            </>
          )}
        </main>
      </div>
    </div>
  )
}

export default function BankPage() {
  return (
    <BankDataProvider>
      <SettingsProvider>
        <BankShell />
      </SettingsProvider>
    </BankDataProvider>
  )
}
