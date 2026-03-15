-- Enable necessary extensions
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- ------------------------------------------------------------
-- 1. USERS TABLE (extends auth.users)
-- ------------------------------------------------------------
CREATE TABLE public.users (
    id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    email TEXT UNIQUE NOT NULL,
    full_name TEXT,
    avatar_url TEXT
);

COMMENT ON TABLE public.users IS 'Extended user profile data linked to Supabase auth.users';

-- Automatically update updated_at
CREATE OR REPLACE FUNCTION update_updated_at_column()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER set_users_updated_at
    BEFORE UPDATE ON public.users
    FOR EACH ROW
    EXECUTE FUNCTION update_updated_at_column();

-- Enable RLS
ALTER TABLE public.users ENABLE ROW LEVEL SECURITY;

-- Policies
CREATE POLICY "Users can view own profile"
    ON public.users FOR SELECT
    USING (auth.uid() = id);

CREATE POLICY "Users can update own profile"
    ON public.users FOR UPDATE
    USING (auth.uid() = id);

-- ------------------------------------------------------------
-- 2. PROJECTS TABLE
-- ------------------------------------------------------------
CREATE TABLE public.projects (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    client_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    description TEXT,
    status TEXT NOT NULL DEFAULT 'initiated',
    CHECK (status IN ('initiated', 'auditing', 'building', 'completed', 'archived'))
);

CREATE TRIGGER set_projects_updated_at
    BEFORE UPDATE ON public.projects
    FOR EACH ROW
    EXECUTE FUNCTION update_updated_at_column();

ALTER TABLE public.projects ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Project owners can select"
    ON public.projects FOR SELECT
    USING (auth.uid() = client_id);

CREATE POLICY "Project owners can update"
    ON public.projects FOR UPDATE
    USING (auth.uid() = client_id);

CREATE POLICY "Authenticated users can insert projects"
    ON public.projects FOR INSERT
    WITH CHECK (auth.uid() = client_id);

-- ------------------------------------------------------------
-- 3. WORKFLOWS TABLE
-- ------------------------------------------------------------
CREATE TABLE public.workflows (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    project_id UUID REFERENCES public.projects(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    description TEXT,
    steps JSONB,
    status TEXT NOT NULL DEFAULT 'draft',
    CHECK (status IN ('draft', 'active', 'completed', 'archived'))
);

CREATE TRIGGER set_workflows_updated_at
    BEFORE UPDATE ON public.workflows
    FOR EACH ROW
    EXECUTE FUNCTION update_updated_at_column();

ALTER TABLE public.workflows ENABLE ROW LEVEL SECURITY;

-- Simplified RLS – refine as needed for multi‑user access
CREATE POLICY "Authenticated users can view workflows"
    ON public.workflows FOR SELECT
    USING (true);

CREATE POLICY "Authenticated users can insert workflows"
    ON public.workflows FOR INSERT
    WITH CHECK (true);

CREATE POLICY "Authenticated users can update workflows"
    ON public.workflows FOR UPDATE
    USING (true);

-- ------------------------------------------------------------
-- 4. AUDIT_ARTIFACTS TABLE
-- ------------------------------------------------------------
CREATE TABLE public.audit_artifacts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    project_id UUID NOT NULL REFERENCES public.projects(id) ON DELETE CASCADE,
    artifact_type TEXT NOT NULL,
    content JSONB,
    generated_by TEXT NOT NULL DEFAULT 'OpsDiscovery'
);

CREATE TRIGGER set_audit_artifacts_updated_at
    BEFORE UPDATE ON public.audit_artifacts
    FOR EACH ROW
    EXECUTE FUNCTION update_updated_at_column();

ALTER TABLE public.audit_artifacts ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Project owners can view audit artifacts"
    ON public.audit_artifacts FOR SELECT
    USING (EXISTS (
        SELECT 1 FROM public.projects
        WHERE projects.id = audit_artifacts.project_id
        AND projects.client_id = auth.uid()
    ));

-- Insert allowed only for service role / agent (will be enforced via application)
-- We'll rely on Supabase's service role key for agent functions.
CREATE POLICY "Agents can insert audit artifacts"
    ON public.audit_artifacts FOR INSERT
    WITH CHECK (true);  -- In production, restrict to service role only

-- ------------------------------------------------------------
-- 5. CAPSULE_METADATA TABLE
-- ------------------------------------------------------------
CREATE TABLE public.capsule_metadata (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    project_id UUID REFERENCES public.projects(id) ON DELETE SET NULL,
    name TEXT NOT NULL,
    description TEXT,
    version TEXT NOT NULL DEFAULT '1.0.0',
    status TEXT NOT NULL DEFAULT 'draft',
    storage_path TEXT,
    generated_by TEXT NOT NULL DEFAULT 'CapsuleForge',
    CHECK (status IN ('draft', 'published', 'archived'))
);

CREATE TRIGGER set_capsule_metadata_updated_at
    BEFORE UPDATE ON public.capsule_metadata
    FOR EACH ROW
    EXECUTE FUNCTION update_updated_at_column();

ALTER TABLE public.capsule_metadata ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Anyone can view published capsules"
    ON public.capsule_metadata FOR SELECT
    USING (status = 'published');

CREATE POLICY "Agents can insert capsule metadata"
    ON public.capsule_metadata FOR INSERT
    WITH CHECK (true);  -- Restrict via service role

-- ------------------------------------------------------------
-- 6. REVENUE_EVENTS TABLE
-- ------------------------------------------------------------
CREATE TABLE public.revenue_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    event_type TEXT NOT NULL,
    payload JSONB NOT NULL,
    processed_by TEXT DEFAULT 'RevenueScribe',
    processed_at TIMESTAMPTZ,
    status TEXT NOT NULL DEFAULT 'pending',
    CHECK (status IN ('pending', 'processed', 'failed'))
);

ALTER TABLE public.revenue_events ENABLE ROW LEVEL SECURITY;

-- Only service role should insert; we'll keep policy open but secure via webhook secret
CREATE POLICY "Service role can insert revenue events"
    ON public.revenue_events FOR INSERT
    WITH CHECK (true);

-- ------------------------------------------------------------
-- 7. AGENT_TASKS TABLE
-- ------------------------------------------------------------
CREATE TABLE public.agent_tasks (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    agent_name TEXT NOT NULL,
    task_type TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'pending',
    payload JSONB,
    result JSONB,
    project_id UUID REFERENCES public.projects(id) ON DELETE CASCADE,
    CHECK (status IN ('pending', 'in_progress', 'completed', 'failed'))
);

CREATE TRIGGER set_agent_tasks_updated_at
    BEFORE UPDATE ON public.agent_tasks
    FOR EACH ROW
    EXECUTE FUNCTION update_updated_at_column();

ALTER TABLE public.agent_tasks ENABLE ROW LEVEL SECURITY;

-- Agents can manage tasks (in practice, only service role)
CREATE POLICY "Agents can manage tasks"
    ON public.agent_tasks FOR ALL
    USING (true);  -- Restrict via service role

-- ------------------------------------------------------------
-- OPTIONAL: Create indexes for performance
-- ------------------------------------------------------------
CREATE INDEX idx_projects_client_id ON public.projects(client_id);
CREATE INDEX idx_audit_artifacts_project_id ON public.audit_artifacts(project_id);
CREATE INDEX idx_agent_tasks_status ON public.agent_tasks(status);
CREATE INDEX idx_revenue_events_status ON public.revenue_events(status);

-- ------------------------------------------------------------
-- 8. ENABLE REALTIME
-- ------------------------------------------------------------
ALTER PUBLICATION supabase_realtime ADD TABLE public.projects;
ALTER PUBLICATION supabase_realtime ADD TABLE public.agent_tasks;
ALTER PUBLICATION supabase_realtime ADD TABLE public.workflows;
ALTER PUBLICATION supabase_realtime ADD TABLE public.audit_artifacts;
