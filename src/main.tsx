import { StrictMode } from "react"
import { createRoot } from "react-dom/client"
import "@/app/globals.css"
import BankPage from "@/app/page"

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <BankPage />
  </StrictMode>,
)
