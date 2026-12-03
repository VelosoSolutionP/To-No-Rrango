using System;
using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using ToNoRango.Infrastructure.Persistence;

#nullable disable

namespace ToNoRango.Infrastructure.Persistence.Migrations
{
    /// <summary>Nudge for a sale left in the chat and invitations to customers who stopped ordering.</summary>
    [DbContext(typeof(ToNoRangoDbContext))]
    [Migration("20261203100000_ConversaFriaEClienteSumido")]
    public partial class ConversaFriaEClienteSumido : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "RecoveryReminderAt", schema: "messaging", table: "conversations", type: "timestamp with time zone", nullable: true);

            migrationBuilder.CreateTable(
                name: "winback_settings",
                schema: "marketing",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    TenantId = table.Column<Guid>(type: "uuid", nullable: false),
                    EstablishmentId = table.Column<Guid>(type: "uuid", nullable: false),
                    IsEnabled = table.Column<bool>(type: "boolean", nullable: false),
                    CouponId = table.Column<Guid>(type: "uuid", nullable: true),
                    InactiveDays = table.Column<int>(type: "integer", nullable: false)
                },
                constraints: table => table.PrimaryKey("PK_winback_settings", column => column.Id));

            migrationBuilder.CreateTable(
                name: "winback_contacts",
                schema: "marketing",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    TenantId = table.Column<Guid>(type: "uuid", nullable: false),
                    EstablishmentId = table.Column<Guid>(type: "uuid", nullable: false),
                    PhoneKey = table.Column<string>(type: "character varying(20)", maxLength: 20, nullable: false),
                    LastSentAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    OptedOutAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true)
                },
                constraints: table => table.PrimaryKey("PK_winback_contacts", column => column.Id));

            migrationBuilder.CreateIndex(name: "IX_winback_settings_EstablishmentId", schema: "marketing", table: "winback_settings", column: "EstablishmentId", unique: true);
            migrationBuilder.CreateIndex(name: "IX_winback_settings_TenantId", schema: "marketing", table: "winback_settings", column: "TenantId");
            migrationBuilder.CreateIndex(name: "IX_winback_contacts_EstablishmentId_PhoneKey", schema: "marketing", table: "winback_contacts", columns: new[] { "EstablishmentId", "PhoneKey" }, unique: true);
            migrationBuilder.CreateIndex(name: "IX_winback_contacts_TenantId", schema: "marketing", table: "winback_contacts", column: "TenantId");
        }

        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(name: "RecoveryReminderAt", schema: "messaging", table: "conversations");
            migrationBuilder.DropTable(name: "winback_settings", schema: "marketing");
            migrationBuilder.DropTable(name: "winback_contacts", schema: "marketing");
        }
    }
}
