import type { Metadata } from "next";
import { ProductDemo } from "@/components/demo/product-demo";

export const metadata: Metadata = {
  title: "Product demo | Cosign",
  description: "Explore a read-only preview of the Creator and Brand workspaces.",
  robots: { index: false, follow: false },
};

export default function ProductDemoPage() {
  return <ProductDemo />;
}
