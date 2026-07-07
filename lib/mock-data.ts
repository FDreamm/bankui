// ============================================================
//  lib/mock-data.ts
//  Browser-dev fallback bootstrap. Used only when running outside
//  FiveM (isEnvBrowser === true) so the UI stays fully interactive
//  on localhost.
// ============================================================

import type { BankBootstrap } from "./bank-types"

export const mockBootstrap: BankBootstrap = {
  player: {
    citizenid: "ABC12345",
    name: "John Doe",
    cash: 5400,
    bank: 125750,
    job: { name: "police", label: "Los Santos Polisi", grade: 4, isBoss: true },
  },
  personalAccounts: [
    {
      id: 1,
      name: "Vadesiz Hesap",
      accountNumber: "7K4M9X2A",
      balance: 125750,
      type: "personal",
    },
  ],
  sharedAccounts: [
    {
      id: 2,
      name: "Aile Hesabı",
      accountNumber: "3C5R7W0L",
      balance: 32500,
      type: "shared",
      isOwner: true,
      members: [
        { citizenid: "ABC12345", name: "John Doe", role: "Sahip", permissions: ["all"] },
        { citizenid: "DEF67890", name: "Sarah Doe", role: "Üye", permissions: ["view", "transfer"] },
      ],
    },
    {
      id: 3,
      name: "Yatırım Havuzu",
      accountNumber: "9A2F4H8K",
      balance: 78900,
      type: "shared",
      isOwner: true,
      members: [
        { citizenid: "ABC12345", name: "John Doe", role: "Sahip", permissions: ["all"] },
        { citizenid: "GHI11223", name: "Mike K.", role: "Üye", permissions: ["view"] },
      ],
    },
  ],
  businessAccounts: [
    {
      id: 4,
      name: "ABC Şirketi",
      accountNumber: "3K9P2M7X",
      balance: 458200,
      type: "business",
      isOwner: true,
      members: [
        { citizenid: "ABC12345", name: "John Doe", role: "Sahip", permissions: ["all"] },
        { citizenid: "JKL44556", name: "Emily J.", role: "Muhasebeci", permissions: ["view", "transfer", "invoice"] },
        { citizenid: "MNO77889", name: "David W.", role: "Çalışan", permissions: ["view"] },
      ],
    },
  ],
  transactions: [
    { id: 1, account_number: "7K4M9X2A", account_name: "Vadesiz Hesap", type: "in", amount: 15000, description: "Maaş Yatırma", counterparty: "ABC Şirketi", actor_name: "ABC Şirketi", created_at: "2024-01-15 09:30:00" },
    { id: 2, account_number: "7K4M9X2A", account_name: "Vadesiz Hesap", type: "out", amount: 2500, description: "Kira Ödemesi", counterparty: "Emlak Yönetim Ltd.", actor_name: "John Doe", created_at: "2024-01-14 14:22:00" },
    { id: 3, account_number: "3C5R7W0L", account_name: "Aile Hesabı", type: "in", amount: 500, description: "Gelen Transfer", counterparty: "Sarah Doe", actor_name: "Sarah Doe", created_at: "2024-01-13 16:45:00" },
    { id: 4, account_number: "3C5R7W0L", account_name: "Aile Hesabı", type: "out", amount: 186, description: "Market Alışverişi", counterparty: "Migros", actor_name: "John Doe", created_at: "2024-01-12 11:15:00" },
    { id: 5, account_number: "7K4M9X2A", account_name: "Vadesiz Hesap", type: "withdraw", amount: 120, description: "Para çekme", counterparty: "John Doe", actor_name: "John Doe", created_at: "2024-01-11 08:00:00" },
  ],
  invoices: {
    received: [
      { id: 10, invoice_no: "FTR-2024-010", sender: "XCORP", sender_name: "Elektrik Şirketi", receiver: "ABC12345", amount: 520, description: "Elektrik Faturası - Şubat 2024", status: "pending", due_date: "2024-02-15", created_at: "2024-02-01 00:00:00", paid_at: null },
      { id: 11, invoice_no: "FTR-2024-011", sender: "WCORP", sender_name: "Su İdaresi", receiver: "ABC12345", amount: 95, description: "Su Faturası - Şubat 2024", status: "pending", due_date: "2024-02-20", created_at: "2024-02-02 00:00:00", paid_at: null },
    ],
    sent: [
      { id: 1, invoice_no: "FTR-2024-001", sender: "ABC12345", sender_name: "John Doe", receiver: "DEF67890", amount: 450, description: "Danışmanlık Hizmeti", status: "paid", due_date: "2024-01-15", created_at: "2024-01-01 00:00:00", paid_at: "2024-01-14 00:00:00" },
    ],
  },
  config: {
    roles: ["Çalışan", "Muhasebeci", "Yönetici"],
    ownerRole: "Sahip",
    permissions: ["view", "transfer", "invoice", "delete_invoice", "members", "all"],
  },
}
