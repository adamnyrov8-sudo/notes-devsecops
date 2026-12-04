using System.Net.Http.Json;
using Npgsql;

var builder = WebApplication.CreateBuilder(args);
builder.Services.AddHttpClient();
var app = builder.Build();

var connString = Environment.GetEnvironmentVariable("ConnectionStrings__DefaultConnection") 
    ?? throw new InvalidOperationException("Connection string not found");
var tagsServiceUrl = Environment.GetEnvironmentVariable("TagsServiceUrl") ?? "http://tags-service:8080";
var auditServiceUrl = Environment.GetEnvironmentVariable("AuditServiceUrl") ?? "http://audit-service:8080";

await using (var conn = new NpgsqlConnection(connString))
{
    await conn.OpenAsync();
    await using var cmd = new NpgsqlCommand(@"
        CREATE TABLE IF NOT EXISTS notes (
            id SERIAL PRIMARY KEY,
            title VARCHAR(200) NOT NULL,
            content TEXT NOT NULL,
            created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
        );", conn);
    await cmd.ExecuteNonQueryAsync();
}

app.MapGet("/health", () => Results.Ok(new { status = "healthy", service = "notes-service" }));

app.MapPost("/api/notes", async (NoteRequest req, IHttpClientFactory httpFactory) =>
{
    int noteId;
    DateTime createdAt;

    await using (var conn = new NpgsqlConnection(connString))
    {
        await conn.OpenAsync();
        await using var cmd = new NpgsqlCommand(
            "INSERT INTO notes (title, content) VALUES (@t, @c) RETURNING id, created_at", conn);
        cmd.Parameters.AddWithValue("t", req.Title);
        cmd.Parameters.AddWithValue("c", req.Content);

        await using var reader = await cmd.ExecuteReaderAsync();
        await reader.ReadAsync();
        noteId = reader.GetInt32(0);
        createdAt = reader.GetDateTime(1);
    }

    var client = httpFactory.CreateClient();

    // 1. Вызов tags-service для анализа тегов
    var tagResp = await client.PostAsJsonAsync($"{tagsServiceUrl}/api/tags/analyze", new { NoteId = noteId, req.Title, req.Content });
    var tagData = tagResp.IsSuccessStatusCode ? await tagResp.Content.ReadFromJsonAsync<object>() : null;

    // 2. Вызов audit-service для логирования события
    await client.PostAsJsonAsync($"{auditServiceUrl}/api/audit", new
    {
        Action = "NOTE_CREATED",
        EntityId = noteId,
        Details = $"Создана заметка: '{req.Title}'"
    });

    return Results.Created($"/api/notes/{noteId}", new
    {
        id = noteId,
        req.Title,
        req.Content,
        createdAt,
        tagsResult = tagData
    });
});

app.MapGet("/api/notes", async () =>
{
    var notes = new List<object>();
    await using var conn = new NpgsqlConnection(connString);
    await conn.OpenAsync();
    await using var cmd = new NpgsqlCommand("SELECT id, title, content, created_at FROM notes ORDER BY id DESC", conn);
    await using var reader = await cmd.ExecuteReaderAsync();
    while (await reader.ReadAsync())
    {
        notes.Add(new
        {
            id = reader.GetInt32(0),
            title = reader.GetString(1),
            content = reader.GetString(2),
            createdAt = reader.GetDateTime(3)
        });
    }
    return Results.Ok(notes);
});

app.Run();
record NoteRequest(string Title, string Content);
