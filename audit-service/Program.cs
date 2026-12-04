using Npgsql;

var builder = WebApplication.CreateBuilder(args);
var app = builder.Build();

var connString = Environment.GetEnvironmentVariable("ConnectionStrings__DefaultConnection") 
    ?? throw new InvalidOperationException("Connection string not found");

await using (var conn = new NpgsqlConnection(connString))
{
    await conn.OpenAsync();
    await using var cmd = new NpgsqlCommand(@"
        CREATE TABLE IF NOT EXISTS audit_logs (
            id SERIAL PRIMARY KEY,
            action VARCHAR(100) NOT NULL,
            entity_id INT NOT NULL,
            details TEXT NOT NULL,
            created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
        );", conn);
    await cmd.ExecuteNonQueryAsync();
}

app.MapGet("/health", () => Results.Ok(new { status = "healthy", service = "audit-service" }));

app.MapPost("/api/audit", async (AuditRequest req) =>
{
    await using var conn = new NpgsqlConnection(connString);
    await conn.OpenAsync();
    await using var cmd = new NpgsqlCommand(
        "INSERT INTO audit_logs (action, entity_id, details) VALUES (@a, @e, @d) RETURNING id, created_at", conn);
    cmd.Parameters.AddWithValue("a", req.Action);
    cmd.Parameters.AddWithValue("e", req.EntityId);
    cmd.Parameters.AddWithValue("d", req.Details);

    await using var reader = await cmd.ExecuteReaderAsync();
    await reader.ReadAsync();
    return Results.Created($"/api/audit/{reader.GetInt32(0)}", new
    {
        id = reader.GetInt32(0),
        req.Action,
        req.EntityId,
        req.Details,
        createdAt = reader.GetDateTime(1)
    });
});

app.MapGet("/api/audit", async () =>
{
    var logs = new List<object>();
    await using var conn = new NpgsqlConnection(connString);
    await conn.OpenAsync();
    await using var cmd = new NpgsqlCommand("SELECT id, action, entity_id, details, created_at FROM audit_logs ORDER BY id DESC", conn);
    await using var reader = await cmd.ExecuteReaderAsync();
    while (await reader.ReadAsync())
    {
        logs.Add(new
        {
            id = reader.GetInt32(0),
            action = reader.GetString(1),
            entityId = reader.GetInt32(2),
            details = reader.GetString(3),
            createdAt = reader.GetDateTime(4)
        });
    }
    return Results.Ok(logs);
});

app.Run();
record AuditRequest(string Action, int EntityId, string Details);
