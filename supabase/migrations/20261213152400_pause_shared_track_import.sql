-- Temporarily pause shared-track imports while the guest dashboard is repaired.
-- This preserves the RPC signature and grants; the function can be restored from
-- the prior migration once guest-mode regression tests pass.
CREATE OR REPLACE FUNCTION public.import_track_from_share(p_code text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  RAISE EXCEPTION USING
    ERRCODE = '55000',
    MESSAGE = 'Track importing is temporarily paused while the guest dashboard is being fixed.';
END;
$function$;
