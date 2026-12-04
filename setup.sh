#!/bin/bash
set -e

mkdir -p notes-service tags-service audit-service docs/screenshots

# 1. AUDIT SERVICE
cat << 'EOF' > audit-service/AuditService.csproj
<Project Sdk="Microsoft.NET.Sdk.Web">
  <PropertyGroup>
    <TargetFramework>net8.0</TargetFramework>
    <Nullable>enable</Nullable>
    <ImplicitUsings>enable</ImplicitUsings>
  </PropertyGroup>
  <ItemGroup>
    <PackageReference Include="Npgsql" Version="8.0.5" />
  </ItemGroup>
</Project>
EOF

cat << 'EOF' > audit-service/Program.cs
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
EOF

cat << 'EOF' > audit-service/Dockerfile
FROM ://microsoft.com AS build
WORKDIR /src
COPY AuditService.csproj .
RUN dotnet restore
COPY Program.cs .
RUN dotnet publish -c Release -o /app

FROM ://microsoft.com
WORKDIR /app
COPY --from=build /app .
EXPOSE 8080
ENTRYPOINT ["dotnet", "AuditService.dll"]
EOF

# 2. TAGS SERVICE
cat << 'EOF' > tags-service/TagsService.csproj
<Project Sdk="Microsoft.NET.Sdk.Web">
  <PropertyGroup>
    <TargetFramework>net8.0</TargetFramework>
    <Nullable>enable</Nullable>
    <ImplicitUsings>enable</ImplicitUsings>
  </PropertyGroup>
  <ItemGroup>
    <PackageReference Include="Npgsql" Version="8.0.5" />
  </ItemGroup>
</Project>
EOF

cat << 'EOF' > tags-service/Program.cs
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
EOF

cat << 'EOF' > tags-service/Dockerfile
FROM ://microsoft.com AS build
WORKDIR /src
COPY TagsService.csproj .
RUN dotnet restore
COPY Program.cs .
RUN dotnet publish -c Release -o /app

FROM ://microsoft.com
WORKDIR /app
COPY --from=build /app .
EXPOSE 8080
ENTRYPOINT ["dotnet", "TagsService.dll"]
EOF

# 3. NOTES SERVICE (Главный сервис с HTTP-вызовами в tags-service и audit-service)
cat << 'EOF' > notes-service/NotesService.csproj
<Project Sdk="Microsoft.NET.Sdk.Web">
  <PropertyGroup>
    <TargetFramework>net8.0</TargetFramework>
    <Nullable>enable</Nullable>
    <ImplicitUsings>enable</ImplicitUsings>
  </PropertyGroup>
  <ItemGroup>
    <PackageReference Include="Npgsql" Version="8.0.5" />
  </ItemGroup>
</Project>
EOF

cat << 'EOF' > notes-service/Program.cs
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
EOF
EOF
