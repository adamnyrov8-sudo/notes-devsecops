using Npgsql;

var builder = WebApplication.CreateBuilder(args);
var app = builder.Build();

var connString = Environment.GetEnvironmentVariable("ConnectionStrings__DefaultConnection") 
    ?? throw new InvalidOperationException("Connection string not found");

await using (var conn = new NpgsqlConnection(connString))
{
    await conn.OpenAsync();
    await using var cmd = new NpgsqlCommand(@"
        CREATE TABLE IF NOT EXISTS note_tags (
            id SERIAL PRIMARY KEY,
            note_id INT NOT NULL,
            tag VARCHAR(50) NOT NULL
        );", conn);
    await cmd.ExecuteNonQueryAsync();
}

app.MapGet("/health", () => Results.Ok(new { status = "healthy", service = "tags-service" }));

app.MapPost("/api/tags/analyze", async (TagAnalyzeRequest req) =>
{
    var text = $"{req.Title} {req.Content}".ToLowerInvariant();
    var detected = new List<string>();

    if (text.Contains("docker") || text.Contains("devsecops") || text.Contains("безопасн")) detected.Add("#devsecops");
    if (text.Contains("учеб") || text.Contains("лаб") || text.Contains("экзамен")) detected.Add("#учеба");
    if (text.Contains("работ") || text.Contains("задач") || text.Contains("проект")) detected.Add("#работа");
    if (text.Contains("срочно") || text.Contains("важно")) detected.Add("#срочно");
    if (detected.Count == 0) detected.Add("#общая");

    await using var conn = new NpgsqlConnection(connString);
    await conn.OpenAsync();

    foreach (var tag in detected)
    {
        await using var cmd = new NpgsqlCommand("INSERT INTO note_tags (note_id, tag) VALUES (@n, @t)", conn);
        cmd.Parameters.AddWithValue("n", req.NoteId);
        cmd.Parameters.AddWithValue("t", tag);
        await cmd.ExecuteNonQueryAsync();
    }

    return Results.Ok(new { noteId = req.NoteId, tags = detected });
});

app.MapGet("/api/tags", async () =>
{
    var items = new List<object>();
    await using var conn = new NpgsqlConnection(connString);
    await conn.OpenAsync();
    await using var cmd = new NpgsqlCommand("SELECT id, note_id, tag FROM note_tags ORDER BY id DESC", conn);
    await using var reader = await cmd.ExecuteReaderAsync();
    while (await reader.ReadAsync())
    {
        items.Add(new { id = reader.GetInt32(0), noteId = reader.GetInt32(1), tag = reader.GetString(2) });
    }
    return Results.Ok(items);
});

app.Run();
record TagAnalyzeRequest(int NoteId, string Title, string Content);
