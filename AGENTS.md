
- Backend is Lovable Cloud; schema changes go through the migration tool into drizzle/migrations. supabase/migrations is legacy history from earlier backends and is not replayed (why: it holds several incompatible from-scratch histories).
