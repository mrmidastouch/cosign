import { currencyFractionDigits } from "./money-format.mjs";
import type { ContractPaymentSchedule } from "./supabase/brand-contracts.ts";

export type ContractInstallment = {
  sequence: number;
  due_on: string;
  amount_minor: number;
  deliverable_ids: string[];
};

export type InstallmentEditorDraft = {
  firstDate: string;
  rows: { amount: string; deliverableIds: string[] }[];
};

export type InstallmentDeliverable = { deliverable_id: string; title: string };

const isoDate = /^\d{4}-\d{2}-\d{2}$/;
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export function installmentDate(firstDueOn: string, sequence: number, schedule: ContractPaymentSchedule): string | null {
  if (schedule === "on_completion" || !isoDate.test(firstDueOn)
      || !Number.isSafeInteger(sequence) || sequence < 1 || sequence > 52) return null;
  const first = new Date(firstDueOn + "T00:00:00Z");
  if (!Number.isFinite(first.getTime()) || first.toISOString().slice(0, 10) !== firstDueOn
      || first.getUTCFullYear() < 1) return null;
  if (schedule === "weekly" || schedule === "biweekly") {
    first.setUTCDate(first.getUTCDate() + (schedule === "weekly" ? 7 : 14) * (sequence - 1));
    return first.getUTCFullYear() <= 9999 ? first.toISOString().slice(0, 10) : null;
  }
  const monthIndex = first.getUTCMonth() + sequence - 1;
  const year = first.getUTCFullYear() + Math.floor(monthIndex / 12);
  if (year > 9999) return null;
  const month = monthIndex % 12;
  const monthEnd = new Date(0);
  monthEnd.setUTCFullYear(year, month + 1, 0);
  const day = Math.min(first.getUTCDate(), monthEnd.getUTCDate());
  return `${String(year).padStart(4, "0")}-${String(month + 1).padStart(2, "0")}-${String(day).padStart(2, "0")}`;
}

export function parseContractInstallments(value: unknown): ContractInstallment[] | null {
  if (!Array.isArray(value) || value.length > 52 || value.length === 1) return null;
  const rows: ContractInstallment[] = [];
  for (const [index, candidate] of value.entries()) {
    if (!candidate || typeof candidate !== "object" || Array.isArray(candidate)) return null;
    const row = candidate as Partial<ContractInstallment>;
    if (row.sequence !== index + 1 || typeof row.due_on !== "string"
        || !installmentDate(row.due_on, 1, "weekly") || typeof row.amount_minor !== "number"
        || !Number.isSafeInteger(row.amount_minor) || row.amount_minor < 1
        || !Array.isArray(row.deliverable_ids) || row.deliverable_ids.length < 1 || row.deliverable_ids.length > 50
        || row.deliverable_ids.some((id) => typeof id !== "string" || !uuid.test(id))) return null;
    const deliverableIds = row.deliverable_ids.map((id) => id.toLowerCase()).sort();
    if (new Set(deliverableIds).size !== deliverableIds.length) return null;
    rows.push({ sequence: row.sequence, due_on: row.due_on, amount_minor: row.amount_minor, deliverable_ids: deliverableIds });
  }
  return rows;
}

export function contractInstallments(terms: Record<string, unknown> | null | undefined): ContractInstallment[] | null {
  const draft = terms?.draft_terms;
  if (!draft || typeof draft !== "object" || !("payment_installments" in draft)) return [];
  return parseContractInstallments(draft.payment_installments);
}

function minorAmount(input: string, currency: string): number {
  const digits = currencyFractionDigits(currency, "en");
  const match = /^(\d{1,16})(?:\.(\d{1,6}))?$/.exec(input.trim());
  if (!match || (match[2]?.length ?? 0) > digits) return 0;
  const amount = Number(match[1] + (match[2] ?? "").padEnd(digits, "0"));
  return Number.isSafeInteger(amount) && amount > 0 ? amount : 0;
}

export function installmentDraftFromSaved(rows: ContractInstallment[], currency: string): InstallmentEditorDraft {
  const digits = currencyFractionDigits(currency, "en");
  return {
    firstDate: rows[0]?.due_on ?? "",
    rows: rows.length === 0 ? [blankInstallment(), blankInstallment()] : rows.map((row) => {
      const padded = String(row.amount_minor).padStart(digits + 1, "0");
      return { amount: digits ? padded.slice(0, -digits) + "." + padded.slice(-digits) : padded,
        deliverableIds: row.deliverable_ids };
    }),
  };
}

export function blankInstallment(): InstallmentEditorDraft["rows"][number] {
  return { amount: "", deliverableIds: [] };
}

export function validContractInstallments(rows: ContractInstallment[], schedule: ContractPaymentSchedule,
  total: number, deliverables: InstallmentDeliverable[]): boolean {
  if (schedule === "on_completion") return rows.length === 0;
  if (rows.length < 2 || rows.length > 52 || deliverables.length === 0
      || !Number.isSafeInteger(total) || total < 1) return false;
  const pinned = new Set(deliverables.map((item) => item.deliverable_id.toLowerCase()));
  const assigned = new Set(rows.flatMap((row) => row.deliverable_ids));
  return assigned.size === pinned.size && [...assigned].every((id) => pinned.has(id))
    && rows.reduce((sum, row) => sum + row.amount_minor, 0) === total
    && rows.every((row, i) => row.due_on === installmentDate(rows[0].due_on, i + 1, schedule));
}

export function buildContractInstallments(draft: InstallmentEditorDraft, schedule: ContractPaymentSchedule,
  currency: string): ContractInstallment[] | null {
  return parseContractInstallments(draft.rows.map((row, index) => ({
    sequence: index + 1,
    due_on: installmentDate(draft.firstDate, index + 1, schedule),
    amount_minor: minorAmount(row.amount, currency),
    deliverable_ids: row.deliverableIds,
  })));
}
