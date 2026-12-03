using System;
using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using ToNoRango.Infrastructure.Persistence;

#nullable disable

namespace ToNoRango.Infrastructure.Persistence.Migrations
{
    /// <summary>Optional live kitchen camera. Only the on/off choice is stored, never images.</summary>
    [DbContext(typeof(ToNoRangoDbContext))]
    [Migration("20261203210000_CameraDaCozinha")]
    public partial class CameraDaCozinha : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "kitchen_camera_settings",
                schema: "orders",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    TenantId = table.Column<Guid>(type: "uuid", nullable: false),
                    EstablishmentId = table.Column<Guid>(type: "uuid", nullable: false),
                    IsEnabled = table.Column<bool>(type: "boolean", nullable: false),
                    TeamInformedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true)
                },
                constraints: table => table.PrimaryKey("PK_kitchen_camera_settings", column => column.Id));

            migrationBuilder.CreateIndex(name: "IX_kitchen_camera_settings_EstablishmentId", schema: "orders", table: "kitchen_camera_settings", column: "EstablishmentId", unique: true);
            migrationBuilder.CreateIndex(name: "IX_kitchen_camera_settings_TenantId", schema: "orders", table: "kitchen_camera_settings", column: "TenantId");
        }

        protected override void Down(MigrationBuilder migrationBuilder) =>
            migrationBuilder.DropTable(name: "kitchen_camera_settings", schema: "orders");
    }
}
