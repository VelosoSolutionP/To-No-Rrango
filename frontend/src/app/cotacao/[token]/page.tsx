import type { Metadata } from "next";
import { SupplierQuoteClient } from "@/components/quotes/SupplierQuoteClient";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: "Cotação · To-No-Rango",
  robots: { index: false, follow: false },
};

export default async function QuotePage({ params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;

  return <SupplierQuoteClient token={decodeURIComponent(token)} />;
}
