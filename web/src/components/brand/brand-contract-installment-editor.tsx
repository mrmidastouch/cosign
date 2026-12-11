import type { ContractPaymentSchedule } from "@/lib/supabase/brand-contracts";
import { blankInstallment, installmentDate, type InstallmentDeliverable, type InstallmentEditorDraft } from "@/lib/contract-payment-plan";
import styles from "./brand-contracts.module.css";

export function BrandContractInstallmentEditor({ schedule, currency, signedTotal, draft, deliverables,
  minimumDate, disabled, valid, onChange }: {
  schedule: ContractPaymentSchedule;
  currency: string;
  signedTotal: string;
  draft: InstallmentEditorDraft;
  deliverables: InstallmentDeliverable[];
  minimumDate: string;
  disabled: boolean;
  valid: boolean;
  onChange: (next: InstallmentEditorDraft) => void;
}) {
  function changeRow(index: number, next: InstallmentEditorDraft["rows"][number]) {
    onChange({ ...draft, rows: draft.rows.map((row, position) => position === index ? next : row) });
  }

  return <fieldset className={styles.installmentEditor} disabled={disabled}>
    <legend>Installments</legend>
    <label htmlFor="brand-contract-first-installment">First due date</label>
    <input id="brand-contract-first-installment" type="date" min={minimumDate} value={draft.firstDate}
      onChange={(event) => onChange({ ...draft, firstDate: event.currentTarget.value })} />
    <p className={styles.installmentSummary}
      id="brand-contract-installment-requirements">Split {signedTotal} across installments. Assign at least one deliverable to each installment and include every deliverable in the plan.</p>
    <ol className={styles.installmentRows}>
      {draft.rows.map((row, index) => {
        const sequence = index + 1;
        const due = installmentDate(draft.firstDate, sequence, schedule);
        return <li key={sequence}>
          <fieldset>
            <legend>Installment {sequence}{due && <> <span className={styles.installmentDue}>{due}</span></>}</legend>
            <label htmlFor={`brand-contract-installment-amount-${sequence}`}>Amount in {currency}</label>
            <input id={`brand-contract-installment-amount-${sequence}`} type="text" inputMode="decimal" maxLength={23}
              value={row.amount} onChange={(event) => changeRow(index, { ...row, amount: event.currentTarget.value })} />
            <div className={styles.installmentAssignments} role="group" aria-label={`Work for installment ${sequence}`}>
              {deliverables.map((item) => {
                const id = item.deliverable_id.toLowerCase();
                const checked = row.deliverableIds.includes(id);
                return <label key={id}><input type="checkbox" checked={checked} value={id}
                  onChange={() => changeRow(index, { ...row, deliverableIds: checked
                    ? row.deliverableIds.filter((value) => value !== id) : [...row.deliverableIds, id] })} />
                  {item.title}
                </label>;
              })}
            </div>
          </fieldset>
        </li>;
      })}
    </ol>
    <div className={styles.installmentControls}>
      <button type="button" disabled={draft.rows.length >= 52}
        onClick={() => onChange({ ...draft, rows: [...draft.rows, blankInstallment()] })}>Add installment</button>
      {draft.rows.length > 2 && <button type="button"
        onClick={() => onChange({ ...draft, rows: draft.rows.slice(0, -1) })}>Remove last installment</button>}
      {valid && <span role="status">Installment plan is ready.</span>}
    </div>
  </fieldset>;
}
