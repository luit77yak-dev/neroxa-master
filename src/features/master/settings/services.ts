import { operationsRequest } from "@/features/master/operations/transport";

export type PlatformSettings = {
  name: string;
  timezone: string;
  currency: string;
  maintenance_mode: boolean;
};

export type SecuritySettings = {
  session_timeout_minutes: number;
  require_reauthentication_for_sensitive_actions: boolean;
};

export type NeroxaLegalProfile = {
  entity_type: "INDIVIDUAL";
  trade_name: string;
  legal_name: string;
  tax_id: string;
  signer_name: string;
  signer_role: string;
};

export type SettingsSnapshot = {
  platform: PlatformSettings;
  security: SecuritySettings;
  legal_profile: NeroxaLegalProfile;
  revision: string;
};

export async function getSettingsSnapshot() {
  return (await operationsRequest("settings-snapshot")) as unknown as SettingsSnapshot;
}

export async function getNeroxaLegalProfile() {
  const result = await operationsRequest("legal-profile");
  return result as unknown as NeroxaLegalProfile;
}

export async function saveSettings(snapshot: SettingsSnapshot) {
  const profile = snapshot.legal_profile;
  const result = await operationsRequest("save-settings", {
    revision: snapshot.revision,
    platform: snapshot.platform,
    security: snapshot.security,
    legal_profile: {
      entity_type: "INDIVIDUAL",
      trade_name: profile.trade_name.trim() || "Neroxa | Soluções Personalizadas",
      legal_name: profile.legal_name.trim(),
      tax_id: profile.tax_id.trim(),
      signer_name: profile.signer_name.trim(),
      signer_role: profile.signer_role.trim(),
    },
  });
  return result.revision as string;
}
