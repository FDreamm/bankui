// ============================================================
//  lib/bank-types.ts
//  Shared types for the bank data contract (mirrors server/main.lua
//  bankui:getData payload).
// ============================================================

export interface BankMember {
  citizenid: string
  name: string
  role: string
  permissions: string[]
}

export interface BankAccount {
  id: number
  name: string
  accountNumber: string
  balance: number
  type: "personal" | "shared" | "business"
  isOwner?: boolean
  /** True if this is a job-owned business account (owner = 'JOB:<jobName>').
   *  Such accounts hide manual member add/remove (membership is auto-managed
   *  from the in-game job) and only the boss can edit member permissions. */
  isJob?: boolean
  members?: BankMember[]
}

export interface BankTransaction {
  id: number
  account_number: string
  /** Joined from bankui_accounts at bootstrap so the UI can show "from which account". */
  account_name: string | null
  type: "deposit" | "withdraw" | "in" | "out"
  amount: number
  description: string | null
  /** The other party (recipient on 'out', sender on 'in', the actor on cash deposit/withdraw). */
  counterparty: string | null
  /** Who actually performed the action — essential for shared/business accounts. */
  actor_name: string | null
  created_at: string
}

export interface BankInvoice {
  id: number
  invoice_no: string
  sender: string
  sender_name: string | null
  receiver: string
  receiver_name?: string | null
  amount: number
  description: string | null
  status: "pending" | "paid" | "overdue"
  due_date: string | null
  created_at: string
  paid_at: string | null
}

export interface BankJob {
  name: string
  label: string
  grade: number
  isBoss: boolean
}

export interface BankBootstrap {
  player: { citizenid: string; name: string; cash: number; bank: number; job: BankJob | null }
  personalAccounts: BankAccount[]
  sharedAccounts: BankAccount[]
  businessAccounts: BankAccount[]
  transactions: BankTransaction[]
  invoices: { received: BankInvoice[]; sent: BankInvoice[] }
  config: { roles: string[]; ownerRole: string; permissions: string[] }
}

export interface ActionResult {
  ok: boolean
  message?: string
}
