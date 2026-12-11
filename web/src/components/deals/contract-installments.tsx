import type { ContractInstallment, InstallmentDeliverable } from "@/lib/contract-payment-plan";
import { formatMinorCurrency } from "@/lib/money-format.mjs";

export function ContractInstallments({ installments, deliverables, currency }: {
  installments: ContractInstallment[];
  deliverables: InstallmentDeliverable[];
  currency: string;
}) {
  const titles = new Map(deliverables.map((item) => [item.deliverable_id.toLowerCase(), item.title]));
  const dateFormat = new Intl.DateTimeFormat(undefined, { dateStyle: "medium", timeZone: "UTC" });
  return <ol aria-label="Contract installments">
    {installments.map((installment) => <li key={installment.sequence}>
      <strong>{formatMinorCurrency(installment.amount_minor, currency)}</strong>
      {" · "}<time dateTime={installment.due_on}>{dateFormat.format(new Date(installment.due_on + "T00:00:00Z"))}</time>
      <div>{installment.deliverable_ids.map((id) => titles.get(id)).join(", ")}</div>
    </li>)}
  </ol>;
}
