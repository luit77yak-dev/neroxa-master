CREATE TRIGGER fixture_contract_immutability BEFORE UPDATE ON public.neroxa_contracts FOR EACH ROW EXECUTE FUNCTION public.prevent_neroxa_contract_commercial_change();
CREATE TRIGGER fixture_contract_proposal BEFORE INSERT OR UPDATE ON public.neroxa_contracts FOR EACH ROW EXECUTE FUNCTION public.validate_neroxa_contract_proposal_integrity();
CREATE TRIGGER fixture_contract_transition BEFORE UPDATE ON public.neroxa_contracts FOR EACH ROW EXECUTE FUNCTION public.validate_neroxa_contract_status_transition();
CREATE TRIGGER fixture_subscription_integrity BEFORE INSERT OR UPDATE ON public.neroxa_subscriptions FOR EACH ROW EXECUTE FUNCTION public.validate_neroxa_subscription_integrity();
CREATE TRIGGER fixture_billing_integrity BEFORE INSERT OR UPDATE ON public.neroxa_billing_records FOR EACH ROW EXECUTE FUNCTION public.validate_neroxa_billing_record_integrity();
