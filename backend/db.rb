# frozen_string_literal: true
require 'open3'
require 'json'
require 'fileutils'

class DB
  attr_reader :path

  def initialize(path)
    @path = path
    FileUtils.mkdir_p(File.dirname(path))
    @mutex = Mutex.new
  end

  def init_schema(schema_path)
    sql = File.read(schema_path)
    exec_script(sql)
  end

  def sql_val(v)
    case v
    when nil
      'NULL'
    when Integer, Float
      if v.is_a?(Float) && (v.nan? || v.infinite?)
        'NULL'
      else
        v.to_s
      end
    when TrueClass
      '1'
    when FalseClass
      '0'
    else
      "'" + v.to_s.gsub("'", "''") + "'"
    end
  end

  def query(sql, params = [])
    formatted = interpolate(sql, params)
    @mutex.synchronize do
      out, err, status = Open3.capture3('sqlite3', '-json', @path, stdin_data: "PRAGMA foreign_keys = ON;\n#{formatted};\n")
      raise "SQLite query error: #{err}\nSQL: #{formatted[0, 500]}" unless status.success?
      txt = out.strip
      return [] if txt.empty?
      JSON.parse(txt)
    end
  end

  def query_one(sql, params = [])
    query(sql, params).first
  end

  def execute(sql, params = [])
    formatted = interpolate(sql, params)
    @mutex.synchronize do
      out, err, status = Open3.capture3('sqlite3', @path, stdin_data: "PRAGMA foreign_keys = ON;\n#{formatted};\n")
      raise "SQLite exec error: #{err}\nSQL: #{formatted[0, 500]}" unless status.success?
      out
    end
  end

  def insert(table, hash)
    cols = hash.keys.map(&:to_s)
    vals = hash.values.map { |v| sql_val(v) }
    sql = "INSERT INTO #{table} (#{cols.join(', ')}) VALUES (#{vals.join(', ')}); SELECT last_insert_rowid() AS id;"
    rows = query(sql)
    rows.first ? rows.first['id'] : nil
  end

  def update(table, id, hash)
    sets = hash.map { |k, v| "#{k} = #{sql_val(v)}" }.join(', ')
    execute("UPDATE #{table} SET #{sets} WHERE id = #{sql_val(id)}")
  end

  def exec_script(sql)
    @mutex.synchronize do
      out, err, status = Open3.capture3('sqlite3', @path, stdin_data: "PRAGMA foreign_keys = ON;\n#{sql}\n")
      raise "SQLite script error: #{err}" unless status.success?
      out
    end
  end

  private

  def interpolate(sql, params)
    return sql if params.nil? || params.empty?
    idx = 0
    sql.gsub('?') do
      val = params[idx]
      idx += 1
      sql_val(val)
    end
  end
end
