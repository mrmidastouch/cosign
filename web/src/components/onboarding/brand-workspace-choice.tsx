"use client";

import Image from "next/image";
import type { BrandWorkspaceOption } from "@/lib/supabase/onboarding-resume";
import type { OnboardingAppearance } from "./appearance-mode";
import styles from "./setup-steps.module.css";

type Props = {
  appearance: OnboardingAppearance;
  workspaces: BrandWorkspaceOption[];
  onChoose: (workspaceId: string) => void;
  onBack: () => void;
};

export function BrandWorkspaceChoice({ appearance, workspaces, onChoose, onBack }: Props) {
  return (
    <main className={`brand-business brand-business--${appearance} ${styles.shell}`} data-setup-step="workspace" aria-labelledby="brand-workspace-title">
      <div className="brand-business__inner">
        <button className="brand-business__back" type="button" onClick={onBack}>← Back</button>
        <Image className="brand-business__wordmark" src="/cosign-wordmark-aligned.png" alt="Cosign" width={2100} height={540} priority />
        <p className="brand-business__step">Brand workspaces</p>
        <h1 id="brand-workspace-title">Choose a workspace</h1>
        <div className="brand-workspace__list">
          {workspaces.map((workspace) => (
            <button className="brand-workspace__option" type="button" key={workspace.workspaceId}
              onClick={() => onChoose(workspace.workspaceId)}>
              <span className="brand-workspace__name">{workspace.brandName}</span>
              <span className="brand-workspace__handle">@{workspace.handle}</span>
              <span className="brand-workspace__arrow" aria-hidden="true">→</span>
            </button>
          ))}
        </div>
      </div>
    </main>
  );
}
