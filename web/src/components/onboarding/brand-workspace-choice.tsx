"use client";

import Image from "next/image";
import type { BrandWorkspaceOption } from "@/lib/supabase/onboarding-resume";
import type { OnboardingAppearance } from "./appearance-choice";

type Props = {
  appearance: OnboardingAppearance;
  workspaces: BrandWorkspaceOption[];
  onChoose: (workspaceId: string) => void;
  onBack: () => void;
};

export function BrandWorkspaceChoice({ appearance, workspaces, onChoose, onBack }: Props) {
  return (
    <main className={`brand-business brand-business--${appearance}`} aria-labelledby="brand-workspace-title">
      <div className="brand-business__inner">
        <button className="brand-business__back" type="button" onClick={onBack}>← Back</button>
        <Image className="brand-business__wordmark" src="/cosign-wordmark.png" alt="Cosign" width={500} height={140} priority />
        <p className="brand-business__step">Brand workspaces</p>
        <h1 id="brand-workspace-title">Choose your Brand</h1>
        <p className="brand-business__intro">Continue the saved setup for one of your Brands.</p>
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
