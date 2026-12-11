"use client";

export function PrintAgreementButton({ className }: { className: string }) {
  return <button type="button" className={className} onClick={() => window.print()}>
    Print or save PDF
  </button>;
}
