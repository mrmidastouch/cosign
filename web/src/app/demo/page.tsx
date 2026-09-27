import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { ProductDemo } from "@/components/demo/product-demo";
import { accountlessDemoPreviewReady } from "@/lib/accountless-demo-preview";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: "Product demo | Cosign",
  description: "Explore a read-only preview of the Creator and Brand workspaces.",
  robots: { index: false, follow: false },
};

export default function ProductDemoPage() {
  if (!accountlessDemoPreviewReady()) notFound();
  return <ProductDemo />;
}
