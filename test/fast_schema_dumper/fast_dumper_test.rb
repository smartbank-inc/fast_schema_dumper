# frozen_string_literal: true

require "test_helper"
require "fast_schema_dumper/fast_dumper"

class FastSchemaDumperTest < Minitest::Test
  INTERNAL_TABLES = %w[
    ar_internal_metadata schema_migrations
  ].freeze

  TABLES = %w[
    users posts comments profiles products events people categories addresses
  ].freeze

  def setup
    setup_database_connection!
    @conn = ActiveRecord::Base.connection
    reset_test_tables!

    @conn.execute <<~SQL
      CREATE TABLE users (
        id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
        name VARCHAR(100) NOT NULL,
        email VARCHAR(255) NOT NULL DEFAULT '',
        age INT UNSIGNED,
        score DECIMAL(10,2) DEFAULT '0.00',
        rating FLOAT DEFAULT '0',
        active TINYINT(1) NOT NULL DEFAULT 1,
        role TINYINT NOT NULL DEFAULT 0,
        bio TEXT,
        long_bio MEDIUMTEXT,
        metadata JSON,
        avatar BINARY(16),
        born_on DATE,
        login_at DATETIME,
        preferences VARCHAR(255) COLLATE utf8mb4_bin,
        activation_code VARCHAR(32) COLLATE utf8mb4_bin NOT NULL COMMENT 'Activation code',
        created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
        UNIQUE INDEX index_users_on_email (email),
        INDEX index_users_on_name_and_age (name, age)
      ) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci COMMENT='User accounts'
    SQL

    @conn.execute <<~SQL
      CREATE TABLE posts (
        id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
        user_id BIGINT NOT NULL,
        title VARCHAR(255) NOT NULL,
        body LONGTEXT,
        status SMALLINT NOT NULL DEFAULT 0,
        published_at DATETIME(6),
        created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
        INDEX index_posts_on_user_id (user_id),
        INDEX index_posts_on_status_and_published_at (status, published_at),
        CONSTRAINT fk_posts_user FOREIGN KEY (user_id) REFERENCES users(id)
      ) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci
    SQL

    @conn.execute <<~SQL
      CREATE TABLE comments (
        id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
        post_id BIGINT NOT NULL,
        user_id BIGINT NOT NULL,
        body TEXT NOT NULL,
        created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
        INDEX index_comments_on_post_id (post_id),
        CONSTRAINT fk_rails_comment_post FOREIGN KEY (post_id) REFERENCES posts(id),
        CONSTRAINT fk_rails_comment_user FOREIGN KEY (user_id) REFERENCES users(id)
      ) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci
    SQL

    @conn.execute <<~SQL
      CREATE TABLE profiles (
        id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
        user_id BIGINT NOT NULL,
        display_name VARCHAR(255),
        full_name VARCHAR(255) AS (CONCAT(display_name, ' (profile)')) VIRTUAL COMMENT 'Profile display label',
        slug VARCHAR(255) AS (LOWER(display_name)) STORED,
        created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
      ) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci
    SQL

    @conn.execute <<~SQL
      CREATE TABLE products (
        id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
        name VARCHAR(255) NOT NULL,
        price INT NOT NULL DEFAULT 0 COMMENT 'Price in cents',
        quantity INT NOT NULL DEFAULT 0,
        created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
        CONSTRAINT chk_products_price CHECK (price >= 0),
        CONSTRAINT chk_products_quantity CHECK (quantity >= 0)
      ) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci COMMENT='Product catalog'
    SQL

    @conn.execute <<~SQL
      CREATE TABLE events (
        id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
        name VARCHAR(100) NOT NULL,
        payload JSON,
        starts_at DATETIME,
        status TINYINT NOT NULL DEFAULT 0,
        UNIQUE INDEX index_events_on_name_when_active ((CASE WHEN status = 1 THEN name END)),
        INDEX index_events_on_lower_name ((LOWER(name))),
        UNIQUE INDEX index_events_on_month_and_name ((MONTH(starts_at)) DESC, name),
        INDEX index_events_on_payload_type ((CAST(payload->>'$.type' AS CHAR(10)))),
        INDEX index_events_on_name (name)
      ) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci
    SQL

    # Referenced tables with irregular plurals, to exercise foreign key column inference
    @conn.execute <<~SQL
      CREATE TABLE people (
        id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY
      ) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci
    SQL

    @conn.execute <<~SQL
      CREATE TABLE categories (
        id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY
      ) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci
    SQL

    @conn.execute <<~SQL
      CREATE TABLE addresses (
        id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
        person_id BIGINT NOT NULL,
        category_id BIGINT,
        owner_id BIGINT,
        editor_id BIGINT,
        reviewer_id BIGINT,
        approver_id BIGINT,
        CONSTRAINT fk_rails_0a1b2c3d4e FOREIGN KEY (person_id) REFERENCES people(id),
        CONSTRAINT fk_rails_5f6a7b8c9d FOREIGN KEY (category_id) REFERENCES categories(id),
        CONSTRAINT fk_rails_e9d8c7b6a5 FOREIGN KEY (owner_id) REFERENCES users(id),
        CONSTRAINT fk_addresses_editor FOREIGN KEY (editor_id) REFERENCES users(id),
        CONSTRAINT fk_rails_1a2b3c4d5e FOREIGN KEY (reviewer_id) REFERENCES users(id) ON DELETE CASCADE,
        CONSTRAINT fk_rails_6f7a8b9c0d FOREIGN KEY (approver_id) REFERENCES users(id) ON DELETE SET NULL ON UPDATE CASCADE
      ) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci
    SQL
  end

  def teardown
    reset_test_tables!
  end

  def test_dump_basic_column_types
    output = dump_schema

    # string
    assert_includes(output, 't.string "name", limit: 100, null: false')
    assert_includes(output, 't.string "email", default: "", null: false')
    # integer (unsigned)
    assert_includes(output, 't.integer "age", unsigned: true')
    # decimal
    assert_includes(output, 't.decimal "score", precision: 10, scale: 2')
    # float
    assert_includes(output, 't.float "rating"')
    # boolean
    assert_includes(output, 't.boolean "active", default: true, null: false')
    # tinyint (non-boolean)
    assert_includes(output, 't.integer "role", limit: 1')
    # text
    assert_includes(output, 't.text "bio"')
    # mediumtext
    assert_includes(output, 't.text "long_bio", size: :medium')
    # json
    assert_includes(output, 't.json "metadata"')
    # binary
    assert_includes(output, 't.binary "avatar"')
    # date
    assert_includes(output, 't.date "born_on"')
    # datetime
    assert_includes(output, 't.datetime "login_at"')
    # datetime with default CURRENT_TIMESTAMP
    assert_includes(output, 't.datetime "created_at", precision: nil, default: -> { "CURRENT_TIMESTAMP" }, null: false')
  end

  def test_dump_collation
    output = dump_schema
    assert_includes(output, 't.string "preferences", collation: "utf8mb4_bin"')
  end

  def test_dump_collation_with_comment
    output = dump_schema
    assert_includes(output, 't.string "activation_code", limit: 32, null: false, collation: "utf8mb4_bin", comment: "Activation code"')
  end

  def test_dump_table_options
    output = dump_schema
    assert_includes(output, 'create_table "users", charset: "utf8mb4", collation: "utf8mb4_general_ci", comment: "User accounts", force: :cascade do |t|')
  end

  def test_dump_indexes
    output = dump_schema

    # unique index
    assert_includes(output, 't.index ["email"], name: "index_users_on_email", unique: true')
    # compound index
    assert_includes(output, 't.index ["name", "age"], name: "index_users_on_name_and_age"')
  end

  def test_dump_functional_indexes
    output = dump_schema

    # single expression index
    assert_includes(output, 't.index "(lower(`name`))", name: "index_events_on_lower_name"')
    # mixed expression + plain column, DESC inlined into the string, no order: option
    assert_includes(output, 't.index "(month(`starts_at`)) DESC, `name`", name: "index_events_on_month_and_name", unique: true')
    # CASE WHEN expression used as a partial-index equivalent
    assert_includes(output, 't.index "(case when (`status` = 1) then `name` end)", name: "index_events_on_name_when_active", unique: true')
    # plain index on the same table keeps array format
    assert_includes(output, 't.index ["name"], name: "index_events_on_name"')
  end

  def test_functional_index_lines_are_sorted_like_active_record
    output = dump_schema
    table_block = output[/^\s*create_table "events".*?^\s*end$/m]
    index_lines = table_block.lines.map(&:strip).select { |line| line.start_with?("t.index") }

    # Rails sorts formatted index statements as strings, so string-form
    # (expression) indexes come before array-form indexes
    assert_equal(
      [
        't.index "(case when (`status` = 1) then `name` end)", name: "index_events_on_name_when_active", unique: true',
        't.index "(cast(json_unquote(json_extract(`payload`,_utf8mb4\'$.type\')) as char(10) charset utf8mb4))", name: "index_events_on_payload_type"',
        't.index "(lower(`name`))", name: "index_events_on_lower_name"',
        't.index "(month(`starts_at`)) DESC, `name`", name: "index_events_on_month_and_name", unique: true',
        't.index ["name"], name: "index_events_on_name"'
      ],
      index_lines
    )
  end

  def test_dump_foreign_keys
    output = dump_schema

    assert_includes(output, 'add_foreign_key "posts", "users"')
    assert_includes(output, 'add_foreign_key "comments", "posts"')
    assert_includes(output, 'add_foreign_key "comments", "users"')
  end

  def test_dump_foreign_keys_infers_column_from_irregular_plurals
    fk_lines = foreign_key_lines(dump_schema)

    # people -> person_id, categories -> category_id: no column: option needed
    assert_includes(fk_lines, 'add_foreign_key "addresses", "people"')
    assert_includes(fk_lines, 'add_foreign_key "addresses", "categories"')
  end

  def test_dump_foreign_key_with_custom_column
    fk_lines = foreign_key_lines(dump_schema)
    assert_includes(fk_lines, 'add_foreign_key "addresses", "users", column: "owner_id"')
  end

  def test_dump_foreign_key_with_custom_name
    fk_lines = foreign_key_lines(dump_schema)
    assert_includes(fk_lines, 'add_foreign_key "posts", "users", name: "fk_posts_user"')
  end

  def test_dump_foreign_key_with_custom_column_and_custom_name
    fk_lines = foreign_key_lines(dump_schema)
    assert_includes(fk_lines, 'add_foreign_key "addresses", "users", column: "editor_id", name: "fk_addresses_editor"')
  end

  def test_dump_foreign_keys_are_sorted_by_table_then_referenced_table
    fk_lines = foreign_key_lines(dump_schema)
    address_lines = fk_lines.select { |line| line.start_with?('add_foreign_key "addresses"') }

    assert_equal(
      [
        'add_foreign_key "addresses", "categories"',
        'add_foreign_key "addresses", "people"',
        'add_foreign_key "addresses", "users", column: "approver_id", on_update: :cascade, on_delete: :nullify',
        'add_foreign_key "addresses", "users", column: "editor_id", name: "fk_addresses_editor"',
        'add_foreign_key "addresses", "users", column: "owner_id"',
        'add_foreign_key "addresses", "users", column: "reviewer_id", on_delete: :cascade'
      ],
      address_lines
    )
  end

  def test_dump_foreign_key_with_on_delete_and_on_update
    fk_lines = foreign_key_lines(dump_schema)

    assert_includes(fk_lines, 'add_foreign_key "addresses", "users", column: "reviewer_id", on_delete: :cascade')
    assert_includes(fk_lines, 'add_foreign_key "addresses", "users", column: "approver_id", on_update: :cascade, on_delete: :nullify')
  end

  def test_dump_foreign_key_with_fk_rails_prefixed_custom_name
    fk_lines = foreign_key_lines(dump_schema)

    # Only "fk_rails_" + 10 hex chars is treated as a Rails-generated name
    assert_includes(fk_lines, 'add_foreign_key "comments", "posts", name: "fk_rails_comment_post"')
    assert_includes(fk_lines, 'add_foreign_key "comments", "users", name: "fk_rails_comment_user"')
  end

  def test_dump_matches_active_record_for_foreign_keys
    expected = foreign_key_lines(dump_active_record_schema)
    actual = foreign_key_lines(dump_schema)

    assert_equal expected, actual, <<~MSG
      Expected foreign keys to match ActiveRecord::SchemaDumper output
      expected: #{expected.inspect}
      actual:   #{actual.inspect}
    MSG
  end

  def test_dump_longtext
    output = dump_schema
    assert_includes(output, 't.text "body", size: :long')
  end

  def test_dump_smallint
    output = dump_schema
    assert_includes(output, 't.integer "status", limit: 2')
  end

  def test_dump_datetime_precision
    output = dump_schema
    # DATETIME without fractional seconds outputs precision: nil
    assert_includes(output, 't.datetime "created_at", precision: nil')
    # DATETIME(6) omits precision (6 is the default when fractional seconds are used)
    assert_includes(output, 't.datetime "published_at"')
  end

  def test_dump_generated_columns
    output = dump_schema
    full_name_definition = column_definition_for(output, "profiles", "full_name")

    # VIRTUAL generated column
    assert_includes(output, 't.virtual "full_name", type: :string, comment: "Profile display label", as:')
    refute_includes(full_name_definition, "stored: true")
    # STORED generated column
    assert_includes(output, 't.virtual "slug", type: :string, as: "lower(`display_name`)", stored: true')
  end

  def test_dump_check_constraints
    output = dump_schema

    assert_includes(output, 't.check_constraint "`price` >= 0", name: "chk_products_price"')
    assert_includes(output, 't.check_constraint "`quantity` >= 0", name: "chk_products_quantity"')
  end

  def test_dump_table_comment
    output = dump_schema
    assert_includes(output, 'create_table "products", charset: "utf8mb4", collation: "utf8mb4_general_ci", comment: "Product catalog", force: :cascade do |t|')
  end

  def test_dump_column_comment
    output = dump_schema
    assert_includes(output, 't.integer "price", default: 0, null: false, comment: "Price in cents"')
  end

  def test_dump_excludes_internal_tables
    create_internal_tables!
    output = dump_schema
    refute_includes(output, 'ar_internal_metadata')
    refute_includes(output, 'schema_migrations')
  ensure
    drop_internal_tables!
  end

  def test_dump_complete_roundtrip
    output = dump_schema

    # Verify all test tables appear in the dump
    TABLES.each do |table|
      assert_includes(output, %(create_table "#{table}"), "Expected table #{table} in dump output")
    end

    # Verify dump ends properly (foreign keys come after table definitions)
    assert_includes(output, "end\n\nadd_foreign_key")
  end

  def test_dump_matches_active_record_for_generated_column_definitions
    active_record_output = dump_active_record_schema
    fast_output = dump_schema

    %w[full_name slug].each do |column_name|
      expected = column_definition_for(active_record_output, "profiles", column_name)
      actual = column_definition_for(fast_output, "profiles", column_name)

      assert_equal expected, actual, <<~MSG
        Expected generated column profiles.#{column_name} to match ActiveRecord::SchemaDumper output
        expected: #{expected.inspect}
        actual:   #{actual.inspect}
      MSG
    end
  end

  def test_dump_matches_active_record_for_collation_and_comment_column_definition
    expected = column_definition_for(dump_active_record_schema, "users", "activation_code")
    actual = column_definition_for(dump_schema, "users", "activation_code")

    assert_equal expected, actual, <<~MSG
      Expected users.activation_code to match ActiveRecord::SchemaDumper output
      expected: #{expected.inspect}
      actual:   #{actual.inspect}
    MSG
  end

  def test_dump_matches_active_record_for_index_lines
    active_record_output = dump_active_record_schema
    fast_output = dump_schema

    TABLES.each do |table|
      expected = index_lines_for(active_record_output, table)
      actual = index_lines_for(fast_output, table)

      assert_equal expected, actual, <<~MSG
        Expected index lines for #{table} to match ActiveRecord::SchemaDumper output
        expected: #{expected.inspect}
        actual:   #{actual.inspect}
      MSG
    end
  end

  private

  def dump_schema
    stream = StringIO.new
    FastSchemaDumper::SchemaDumper.dump(
      ActiveRecord::Base.connection_pool,
      stream,
      ActiveRecord::Base
    )
    stream.string
  end

  def dump_active_record_schema
    stream = StringIO.new
    ActiveRecord::SchemaDumper.dump(
      ActiveRecord::Base.connection_pool,
      stream,
      ActiveRecord::Base
    )
    stream.string
  end

  def column_definition_for(output, table_name, column_name)
    table_block = output[/^\s*create_table "#{table_name}".*?^\s*end$/m]
    raise "Could not find table #{table_name} in schema output" unless table_block

    definition = table_block.lines.find { |line| line.include?("\"#{column_name}\"") }
    raise "Could not find column #{table_name}.#{column_name} in schema output" unless definition

    definition.strip
  end

  def index_lines_for(output, table_name)
    table_block = output[/^\s*create_table "#{table_name}".*?^\s*end$/m]
    raise "Could not find table #{table_name} in schema output" unless table_block

    table_block.lines.map(&:strip).select { |line| line.start_with?("t.index") }
  end

  def foreign_key_lines(output)
    output.lines.map(&:strip).select { |line| line.start_with?("add_foreign_key") }
  end

  def create_internal_tables!
    @conn.execute <<~SQL
      CREATE TABLE schema_migrations (
        version VARCHAR(255) NOT NULL PRIMARY KEY
      ) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci
    SQL

    @conn.execute <<~SQL
      CREATE TABLE ar_internal_metadata (
        `key` VARCHAR(255) NOT NULL PRIMARY KEY,
        value VARCHAR(255),
        created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
      ) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci
    SQL
  end

  def drop_internal_tables!
    INTERNAL_TABLES.each do |table|
      @conn.execute "DROP TABLE IF EXISTS #{table}"
    end
  end

  def reset_test_tables!
    @conn.execute "SET FOREIGN_KEY_CHECKS = 0"
    begin
      TABLES.each do |table|
        @conn.execute "DROP TABLE IF EXISTS #{table}"
      end
    ensure
      @conn.execute "SET FOREIGN_KEY_CHECKS = 1"
    end
  end
end
