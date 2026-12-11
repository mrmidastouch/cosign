export const roleNavigationDestinations = {
  creator: ["Desk", "Board", "Community", "Deals", "Training", "Office"],
  brand: ["Desk", "Campaigns", "Creators", "Contracts", "Inbox", "Team"],
} as const;

export type RoleNavigationRole = keyof typeof roleNavigationDestinations;
export type RoleNavigationLabel =
  (typeof roleNavigationDestinations)[RoleNavigationRole][number];
