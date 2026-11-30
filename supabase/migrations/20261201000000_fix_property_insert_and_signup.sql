-- Fix: "new row violates row-level security policy" on property insert
-- and "Database error saving new user" on signup.
-- Idempotent: safe to re-run in the Supabase SQL editor.

-- ============================================================================
-- PROPERTIES: recreate insert/manage policies explicitly
-- ============================================================================

DROP POLICY IF EXISTS "Authenticated users can submit properties" ON public.properties;
CREATE POLICY "Authenticated users can submit properties"
    ON public.properties
    FOR INSERT
    TO authenticated
    WITH CHECK (auth.uid() IS NOT NULL);

DROP POLICY IF EXISTS "Admins can manage all properties" ON public.properties;
CREATE POLICY "Admins can manage all properties"
    ON public.properties
    FOR ALL
    TO authenticated
    USING (EXISTS (SELECT 1 FROM public.admins WHERE id = auth.uid()))
    WITH CHECK (EXISTS (SELECT 1 FROM public.admins WHERE id = auth.uid()));

DROP POLICY IF EXISTS "Staff can manage properties" ON public.properties;
CREATE POLICY "Staff can manage properties"
    ON public.properties
    FOR ALL
    TO authenticated
    USING (EXISTS (
        SELECT 1 FROM public.crm_staff
        WHERE id = auth.uid() AND is_active = true AND can_manage_properties = true
    ))
    WITH CHECK (EXISTS (
        SELECT 1 FROM public.crm_staff
        WHERE id = auth.uid() AND is_active = true AND can_manage_properties = true
    ));

-- Admin/staff added listings must be visible: default was flipped to 'pending'
-- by 20260624010000_security_fixes.sql, so the app must set approval_status
-- explicitly (see app/admin|staff/properties/new/page.tsx).

-- ============================================================================
-- SIGNUP: harden handle_new_user trigger
-- ============================================================================
-- Runs as owner (bypasses RLS), pinned search_path, and never aborts signup
-- on a duplicate phone/email (the app already checks uniqueness).

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    INSERT INTO public.user_profiles (id, name, phone, email, is_nri, country, state, city)
    VALUES (
        NEW.id,
        COALESCE(NEW.raw_user_meta_data->>'name', ''),
        COALESCE(NEW.raw_user_meta_data->>'phone', ''),
        NEW.email,
        COALESCE((NEW.raw_user_meta_data->>'is_nri')::boolean, false),
        NEW.raw_user_meta_data->>'country',
        NEW.raw_user_meta_data->>'state',
        NEW.raw_user_meta_data->>'city'
    )
    ON CONFLICT DO NOTHING;
    RETURN NEW;
END;
$$;

ALTER FUNCTION public.handle_new_user() OWNER TO postgres;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
    AFTER INSERT ON auth.users
    FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();
