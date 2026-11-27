// Provisional selection labels for the private onboarding preview. Replace
// from the approved screenshot/copy pack before opening signup publicly.
export const CREATOR_NICHES = [
  "Beauty", "Fashion", "Lifestyle", "Food & drink", "Home", "Wellness",
  "Fitness", "Technology", "Travel", "Parenting", "Gaming", "Education",
] as const;

export const CREATIVE_SIGNATURE_TRAITS = [
  "Warm", "Honest", "Playful", "Polished", "Bold", "Calm",
  "Informative", "Creative", "Energetic", "Relatable",
] as const;

/** Present legacy casing as one choice without rewriting saved selections. */
export function creatorChoiceOptions(defaults: readonly string[], selected: readonly string[]): string[] {
  const key = (value: string) => value.trim().toLocaleLowerCase("en-US");
  const seen = new Set(defaults.map(key));
  const options = [...defaults];
  for (const value of selected) {
    if (!seen.has(key(value))) {
      options.push(value);
      seen.add(key(value));
    }
  }
  return options;
}

export function sameCreatorChoice(left: string, right: string): boolean {
  return left.trim().toLocaleLowerCase("en-US") === right.trim().toLocaleLowerCase("en-US");
}
