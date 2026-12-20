# frozen_string_literal: true
require 'csv'
require 'rexml/document'
require 'tmpdir'
require 'fileutils'
require 'open3'

module Importer
  # Parse CSV text (handles UTF-8 BOM, comma or semicolon delimiter) into array of normalized hashes.
  def self.parse_csv_text(text)
    cleaned = text.to_s.sub(/\A\xEF\xBB\xBF/, '')
    first_line = cleaned.lines.first.to_s
    col_sep = first_line.count(';') > first_line.count(',') ? ';' : ','
    rows = CSV.parse(cleaned, headers: true, col_sep: col_sep, liberal_parsing: true)
    headers = rows.headers.compact.map { |h| normalize_header(h) }
    items = []
    rows.each_with_index do |row, idx|
      h = {}
      row.headers.each_with_index do |orig_h, cidx|
        next if orig_h.nil?
        key = normalize_header(orig_h)
        h[key] = row[cidx].to_s.strip
      end
      next if h.values.all?(&:empty?)
      h['_row'] = idx + 2
      items << h
    end
    { 'headers' => headers, 'rows' => items }
  end

  # Parse first worksheet of an .xlsx file using system unzip + REXML (no external gems required)
  def self.parse_xlsx_file(path)
    Dir.mktmpdir('neworg_xlsx_') do |dir|
      _out, err, status = Open3.capture3('unzip', '-q', '-o', path, '-d', dir)
      raise ArgumentError, "Gagal membuka file XLSX: #{err}" unless status.success?

      shared = []
      ss_path = File.join(dir, 'xl', 'sharedStrings.xml')
      if File.exist?(ss_path)
        doc = REXML::Document.new(File.read(ss_path, encoding: 'UTF-8'))
        doc.elements.each('sst/si') do |si|
          txt = +''
          si.elements.each('.//t') { |t| txt << t.text.to_s }
          shared << txt
        end
      end

      sheet_path = File.join(dir, 'xl', 'worksheets', 'sheet1.xml')
      raise ArgumentError, 'Worksheet sheet1.xml tidak ditemukan di file XLSX.' unless File.exist?(sheet_path)
      doc = REXML::Document.new(File.read(sheet_path, encoding: 'UTF-8'))
      raw_rows = []
      doc.elements.each('worksheet/sheetData/row') do |r|
        row_arr = []
        r.elements.each('c') do |c|
          ref = c.attributes['r'].to_s
          col_idx = col_ref_to_index(ref)
          t = c.attributes['t']
          val = nil
          if t == 's'
            v_el = c.elements['v']
            val = v_el ? shared[v_el.text.to_i] : ''
          elsif t == 'inlineStr'
            is_el = c.elements['is']
            val = is_el ? is_el.get_elements('.//t').map { |el| el.text.to_s }.join : ''
          else
            v_el = c.elements['v']
            val = v_el ? v_el.text.to_s : ''
          end
          row_arr[col_idx] = val.to_s.strip
        end
        raw_rows << row_arr unless row_arr.compact.all?(&:empty?)
      end

      return { 'headers' => [], 'rows' => [] } if raw_rows.empty?
      headers = raw_rows.first.map { |h| normalize_header(h.to_s) }
      items = []
      raw_rows[1..].each_with_index do |arr, idx|
        h = {}
        headers.each_with_index do |key, cidx|
          next if key.empty?
          h[key] = arr[cidx].to_s.strip
        end
        next if h.values.all?(&:empty?)
        h['_row'] = idx + 2
        items << h
      end
      { 'headers' => headers.reject(&:empty?), 'rows' => items }
    end
  end

  def self.normalize_header(h)
    h.to_s.strip.downcase.gsub(/[^a-z0-9]+/, '_').gsub(/\A_+|_+\z/, '')
  end

  def self.col_ref_to_index(ref)
    letters = ref.gsub(/[^A-Za-z]/, '').upcase
    idx = 0
    letters.each_byte { |b| idx = idx * 26 + (b - 64) }
    [idx - 1, 0].max
  end
end
