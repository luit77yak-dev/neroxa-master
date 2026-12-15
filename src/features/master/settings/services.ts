import { supabase } from "@/integrations/supabase/client";
import { recordNeroxaAudit } from "@/features/master/clients/services";
import { browserPrivateMasterReads } from "@/features/master/master-private-reads";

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

const privateReads = () => browserPrivateMasterReads(() => supabase.auth.getSession());

export async function getPlatformSettings(): Promise<PlatformSettings> {
  return (await privateReads().settings()).platform;
}

export async function getSecuritySettings(): Promise<SecuritySettings> {
  return (await privateReads().settings()).security;
}

export async function getNeroxaLegalProfile(): Promise<NeroxaLegalProfile> {
  return privateReads().legalProfile();
}

export async function updatePlatformSettings(settings: PlatformSettings) {
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError) throw new Error(userError.message);
  if (!userData.user) throw new Error("Sessão expirada. Entre novamente.");

  const { error } = await supabase.from("neroxa_platform_settings" as never).upsert({
    key: "platform",
    value: settings,
    updated_by_user_id: userData.user.id,
    updated_at: new Date().toISOString(),
  } as never);

  if (error) throw new Error(error.message);

  await recordNeroxaAudit({
    action: "PLATFORM_SETTINGS_UPDATED",
    resourceType: "platform_settings",
    resourceId: "platform",
    details: { keys: Object.keys(settings) },
  });
}

export async function updateSecuritySettings(settings: SecuritySettings) {
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError) throw new Error(userError.message);
  if (!userData.user) throw new Error("Sessão expirada. Entre novamente.");

  const { error } = await supabase.from("neroxa_platform_settings" as never).upsert({
    key: "security",
    value: settings,
    updated_by_user_id: userData.user.id,
    updated_at: new Date().toISOString(),
  } as never);

  if (error) throw new Error(error.message);

  await recordNeroxaAudit({
    action: "SECURITY_SETTINGS_UPDATED",
    resourceType: "platform_settings",
    resourceId: "security",
    details: { keys: Object.keys(settings) },
  });
}

export async function updateNeroxaLegalProfile(profile: NeroxaLegalProfile) {
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError) throw new Error(userError.message);
  if (!userData.user) throw new Error("Sessão expirada. Entre novamente.");

  const normalized: NeroxaLegalProfile = {
    ...profile,
    entity_type: "INDIVIDUAL",
    trade_name: profile.trade_name.trim() || "Neroxa | Soluções Personalizadas",
    legal_name: profile.legal_name.trim(),
    tax_id: profile.tax_id.trim(),
    signer_name: profile.signer_name.trim(),
    signer_role: profile.signer_role.trim(),
  };

  const { error } = await supabase.from("neroxa_platform_settings" as never).upsert({
    key: "legal_profile",
    value: normalized,
    updated_by_user_id: userData.user.id,
    updated_at: new Date().toISOString(),
  } as never);

  if (error) throw new Error(error.message);

  await recordNeroxaAudit({
    action: "NEROXA_LEGAL_PROFILE_UPDATED",
    resourceType: "platform_settings",
    resourceId: "legal_profile",
    details: {
      entityType: normalized.entity_type,
      fields: ["trade_name", "legal_name", "tax_id", "signer_name", "signer_role"],
    },
  });
}
