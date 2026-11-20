using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using ToNoRango.Infrastructure.Persistence;

#nullable disable

namespace ToNoRango.Infrastructure.Persistence.Migrations
{
    /// <summary>Hotel AI ids are long slugs (the .NET one has 141 characters).</summary>
    [DbContext(typeof(ToNoRangoDbContext))]
    [Migration("20261120120000_HotelBotIdLongo")]
    public partial class HotelBotIdLongo : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AlterColumn<string>(
                name: "HotelBotId", schema: "messaging", table: "whatsapp_settings",
                type: "character varying(300)", maxLength: 300, nullable: true,
                oldClrType: typeof(string), oldType: "character varying(120)", oldMaxLength: 120, oldNullable: true);

            migrationBuilder.AlterColumn<string>(
                name: "HotelBotName", schema: "messaging", table: "whatsapp_settings",
                type: "character varying(200)", maxLength: 200, nullable: true,
                oldClrType: typeof(string), oldType: "character varying(120)", oldMaxLength: 120, oldNullable: true);
        }

        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AlterColumn<string>(
                name: "HotelBotId", schema: "messaging", table: "whatsapp_settings",
                type: "character varying(120)", maxLength: 120, nullable: true,
                oldClrType: typeof(string), oldType: "character varying(300)", oldMaxLength: 300, oldNullable: true);

            migrationBuilder.AlterColumn<string>(
                name: "HotelBotName", schema: "messaging", table: "whatsapp_settings",
                type: "character varying(120)", maxLength: 120, nullable: true,
                oldClrType: typeof(string), oldType: "character varying(200)", oldMaxLength: 200, oldNullable: true);
        }
    }
}
