import type { Metadata } from "next";
import { AccountingDownloads } from "@/components/accountant/AccountingDownloads";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: "Fechamento do mês · To-No-Rango",
  robots: { index: false, follow: false },
  referrer: "no-referrer",
};

export default async function AccountingPage({ params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;

  return <AccountingDownloads token={decodeURIComponent(token)} />;
}
