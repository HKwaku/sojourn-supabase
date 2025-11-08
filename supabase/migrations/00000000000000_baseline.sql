


SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;


CREATE SCHEMA IF NOT EXISTS "public";


ALTER SCHEMA "public" OWNER TO "pg_database_owner";


COMMENT ON SCHEMA "public" IS 'standard public schema';



CREATE OR REPLACE FUNCTION "public"."calculate_room_price"("p_room_type_code" character varying, "p_check_in" "date", "p_check_out" "date") RETURNS TABLE("total_price" numeric, "weekday_nights" integer, "weekend_nights" integer, "nights" integer, "currency" character varying)
    LANGUAGE "plpgsql" STABLE
    AS $$
DECLARE
  v_weekday_price DECIMAL;
  v_weekend_price DECIMAL;
  v_currency VARCHAR;
  v_current_date DATE;
  v_weekday_count INTEGER := 0;
  v_weekend_count INTEGER := 0;
  v_total DECIMAL := 0;
BEGIN
  -- Get room pricing with explicit table alias
  SELECT 
    rt.base_price_per_night_weekday,
    rt.base_price_per_night_weekend,
    COALESCE(rt.currency, 'GBP')
  INTO v_weekday_price, v_weekend_price, v_currency
  FROM room_types rt
  WHERE rt.code = p_room_type_code AND rt.is_active = true;
  
  IF v_weekday_price IS NULL THEN
    RETURN;
  END IF;
  
  -- Loop through each night
  v_current_date := p_check_in;
  WHILE v_current_date < p_check_out LOOP
    IF is_weekend_date(v_current_date) THEN
      v_weekend_count := v_weekend_count + 1;
      v_total := v_total + v_weekend_price;
    ELSE
      v_weekday_count := v_weekday_count + 1;
      v_total := v_total + v_weekday_price;
    END IF;
    
    v_current_date := v_current_date + 1;
  END LOOP;
  
  RETURN QUERY SELECT 
    v_total,
    v_weekday_count,
    v_weekend_count,
    v_weekday_count + v_weekend_count,
    v_currency;
END;
$$;


ALTER FUNCTION "public"."calculate_room_price"("p_room_type_code" character varying, "p_check_in" "date", "p_check_out" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."check_multi_room_availability"("p_room_type_code" character varying, "p_check_in" "date", "p_check_out" "date", "p_num_adults" integer) RETURNS TABLE("is_available" boolean, "rooms_required" integer, "message" "text")
    LANGUAGE "plpgsql"
    AS $$
DECLARE
  v_rooms_required INTEGER;
  v_single_room_available BOOLEAN;
BEGIN
  -- Calculate rooms required (2 adults per room)
  v_rooms_required := CEILING(p_num_adults::DECIMAL / 2);
  
  -- If only 1 room needed, use existing function
  IF v_rooms_required = 1 THEN
    SELECT check_room_availability(p_room_type_code, p_check_in, p_check_out)
    INTO v_single_room_available;
    
    IF v_single_room_available THEN
      RETURN QUERY SELECT true, 1, 'Room available for up to 2 adults'::TEXT;
    ELSE
      RETURN QUERY SELECT false, 1, 'No rooms available for these dates'::TEXT;
    END IF;
    RETURN;
  END IF;
  
  -- For multiple rooms, check if base availability exists
  SELECT check_room_availability(p_room_type_code, p_check_in, p_check_out)
  INTO v_single_room_available;
  
  IF NOT v_single_room_available THEN
    RETURN QUERY SELECT 
      false, 
      v_rooms_required, 
      'Not enough availability. ' || v_rooms_required || ' room(s) needed for ' || p_num_adults || ' adults (max 2 per room)'::TEXT;
    RETURN;
  END IF;
  
  -- If we get here, at least one room is available
  -- Note: This is a simplified check. For exact inventory, add total_rooms column to room_types
  RETURN QUERY SELECT 
    true, 
    v_rooms_required, 
    'Booking ' || v_rooms_required || ' room(s) for ' || p_num_adults || ' adults (max 2 per room)'::TEXT;
END;
$$;


ALTER FUNCTION "public"."check_multi_room_availability"("p_room_type_code" character varying, "p_check_in" "date", "p_check_out" "date", "p_num_adults" integer) OWNER TO "postgres";


COMMENT ON FUNCTION "public"."check_multi_room_availability"("p_room_type_code" character varying, "p_check_in" "date", "p_check_out" "date", "p_num_adults" integer) IS 'Checks if room type has availability for a given number of adults. Each room accommodates maximum 2 adults.';



CREATE OR REPLACE FUNCTION "public"."check_room_availability"("p_room_type_code" character varying, "p_check_in" "date", "p_check_out" "date") RETURNS boolean
    LANGUAGE "plpgsql" STABLE
    AS $$
DECLARE
  is_available BOOLEAN;
  room_id UUID;
BEGIN
  -- Get room type ID
  SELECT id INTO room_id FROM room_types 
  WHERE code = p_room_type_code AND is_active = true;
  
  IF room_id IS NULL THEN
    RETURN false;
  END IF;
  
  -- Check for overlapping reservations
  SELECT NOT EXISTS (
    SELECT 1 FROM reservations
    WHERE room_type_id = room_id
      AND status != 'cancelled'
      AND check_in < p_check_out
      AND check_out > p_check_in
  ) INTO is_available;
  
  IF NOT is_available THEN
    RETURN false;
  END IF;
  
  -- Check for blocked dates (if table exists)
  IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_name = 'blocked_dates') THEN
    SELECT NOT EXISTS (
      SELECT 1 FROM blocked_dates
      WHERE room_type_id = room_id
        AND blocked_date >= p_check_in
        AND blocked_date < p_check_out
    ) INTO is_available;
  END IF;
  
  RETURN is_available;
END;
$$;


ALTER FUNCTION "public"."check_room_availability"("p_room_type_code" character varying, "p_check_in" "date", "p_check_out" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."generate_confirmation_code"() RETURNS character varying
    LANGUAGE "plpgsql"
    AS $$
DECLARE
  code VARCHAR;
  exists BOOLEAN;
BEGIN
  LOOP
    code := 'BK' || LPAD(FLOOR(RANDOM() * 1000000)::TEXT, 6, '0');
    SELECT EXISTS(SELECT 1 FROM reservations WHERE confirmation_code = code) INTO exists;
    EXIT WHEN NOT exists;
  END LOOP;
  RETURN code;
END;
$$;


ALTER FUNCTION "public"."generate_confirmation_code"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_available_packages"("p_check_in" "date", "p_check_out" "date") RETURNS TABLE("id" "uuid", "code" character varying, "name" character varying, "description" "text", "package_price" numeric, "currency" character varying, "room_type_code" character varying, "room_type_name" character varying, "nights" integer, "extras" "jsonb", "image_url" "text", "is_featured" boolean)
    LANGUAGE "plpgsql"
    AS $$
BEGIN
  RETURN QUERY
  SELECT 
    p.id,
    p.code,
    p.name,
    p.description,
    p.package_price,
    p.currency,
    rt.code as room_type_code,
    rt.name as room_type_name,
    p.nights,
    (
      SELECT jsonb_agg(
        jsonb_build_object(
          'id', e.id,
          'code', e.code,
          'name', e.name,
          'quantity', pe.quantity
        )
      )
      FROM package_extras pe
      JOIN extras e ON pe.extra_id = e.id
      WHERE pe.package_id = p.id
    ) as extras,
    p.image_url,
    p.is_featured
  FROM packages p
  JOIN room_types rt ON p.room_type_id = rt.id
  WHERE p.is_active = true
    AND (p.valid_from IS NULL OR p.valid_from <= p_check_in)
    AND (p.valid_until IS NULL OR p.valid_until >= p_check_in)
    AND rt.is_active = true
    AND check_room_availability(rt.code, p_check_in, p_check_out) = true
  ORDER BY p.is_featured DESC, p.sort_order, p.name;
END;
$$;


ALTER FUNCTION "public"."get_available_packages"("p_check_in" "date", "p_check_out" "date") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."get_available_packages"("p_check_in" "date", "p_check_out" "date") IS 'Returns all packages available for the specified date range.';



CREATE OR REPLACE FUNCTION "public"."get_available_rooms"("p_check_in" "date", "p_check_out" "date", "p_adults" integer DEFAULT 2) RETURNS TABLE("id" "uuid", "code" character varying, "name" character varying, "description" "text", "weekday_price" numeric, "weekend_price" numeric, "total_price" numeric, "weekday_nights" integer, "weekend_nights" integer, "nights" integer, "max_adults" integer, "image_url" "text", "images" "jsonb", "currency" character varying)
    LANGUAGE "plpgsql" STABLE
    AS $$
BEGIN
  IF p_check_in IS NULL OR p_check_out IS NULL THEN
    RAISE EXCEPTION 'Check-in and check-out dates are required';
  END IF;
  
  IF p_check_out <= p_check_in THEN
    RAISE EXCEPTION 'Check-out must be after check-in';
  END IF;

  RETURN QUERY
  SELECT 
    rt.id,
    rt.code,
    rt.name,
    COALESCE(rt.description, '') as description,
    COALESCE(rt.base_price_per_night_weekday, 0) as weekday_price,
    COALESCE(rt.base_price_per_night_weekend, 0) as weekend_price,
    COALESCE(pricing.total_price, 0) as total_price,
    COALESCE(pricing.weekday_nights, 0) as weekday_nights,
    COALESCE(pricing.weekend_nights, 0) as weekend_nights,
    COALESCE(pricing.nights, 0) as nights,
    COALESCE(rt.max_adults, 2) as max_adults,
    COALESCE(rt.image_url, '') as image_url,
    COALESCE(rt.images, '[]'::JSONB) as images,
    COALESCE(pricing.currency, 'GBP') as currency
  FROM room_types rt
  CROSS JOIN LATERAL calculate_room_price(rt.code, p_check_in, p_check_out) pricing
  WHERE rt.is_active = true
    AND COALESCE(rt.max_adults, 2) >= p_adults
    AND rt.base_price_per_night_weekday IS NOT NULL
    AND rt.base_price_per_night_weekend IS NOT NULL
    AND check_room_availability(rt.code, p_check_in, p_check_out) = true
  ORDER BY pricing.total_price;
END;
$$;


ALTER FUNCTION "public"."get_available_rooms"("p_check_in" "date", "p_check_out" "date", "p_adults" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_package_with_availability"("p_package_code" character varying, "p_check_in" "date", "p_check_out" "date") RETURNS TABLE("id" "uuid", "code" character varying, "name" character varying, "description" "text", "package_price" numeric, "currency" character varying, "room_type_code" character varying, "room_type_name" character varying, "nights" integer, "extras" "jsonb", "image_url" "text", "is_featured" boolean, "is_available" boolean, "availability_message" "text")
    LANGUAGE "plpgsql"
    AS $$
DECLARE
  v_package RECORD;
  v_nights_requested INTEGER;
  v_room_available BOOLEAN;
BEGIN
  -- Get package details (FIXED: removed e.unit_price reference)
  SELECT 
    p.id,
    p.code,
    p.name,
    p.description,
    p.package_price,
    p.currency,
    rt.code as room_type_code,
    rt.name as room_type_name,
    p.nights,
    (
      SELECT jsonb_agg(
        jsonb_build_object(
          'id', e.id,
          'code', e.code,
          'name', e.name,
          'quantity', pe.quantity
        )
      )
      FROM package_extras pe
      JOIN extras e ON pe.extra_id = e.id
      WHERE pe.package_id = p.id
    ) as extras,
    p.image_url,
    p.is_featured
  INTO v_package
  FROM packages p
  JOIN room_types rt ON p.room_type_id = rt.id
  WHERE p.code = p_package_code
    AND p.is_active = true;
  
  IF NOT FOUND THEN
    RETURN;
  END IF;
  
  -- Calculate nights requested
  v_nights_requested := p_check_out - p_check_in;
  
  -- Check if nights match
  IF v_nights_requested != v_package.nights THEN
    RETURN QUERY SELECT 
      v_package.id,
      v_package.code,
      v_package.name,
      v_package.description,
      v_package.package_price,
      v_package.currency,
      v_package.room_type_code,
      v_package.room_type_name,
      v_package.nights,
      v_package.extras,
      v_package.image_url,
      v_package.is_featured,
      false,
      'Package requires exactly ' || v_package.nights || ' nights (you selected ' || v_nights_requested || ' nights)'::TEXT;
    RETURN;
  END IF;
  
  -- Check validity period
  IF v_package.valid_from IS NOT NULL AND p_check_in < v_package.valid_from THEN
    RETURN QUERY SELECT 
      v_package.id,
      v_package.code,
      v_package.name,
      v_package.description,
      v_package.package_price,
      v_package.currency,
      v_package.room_type_code,
      v_package.room_type_name,
      v_package.nights,
      v_package.extras,
      v_package.image_url,
      v_package.is_featured,
      false,
      'Package not available until ' || v_package.valid_from::TEXT;
    RETURN;
  END IF;
  
  IF v_package.valid_until IS NOT NULL AND p_check_in > v_package.valid_until THEN
    RETURN QUERY SELECT 
      v_package.id,
      v_package.code,
      v_package.name,
      v_package.description,
      v_package.package_price,
      v_package.currency,
      v_package.room_type_code,
      v_package.room_type_name,
      v_package.nights,
      v_package.extras,
      v_package.image_url,
      v_package.is_featured,
      false,
      'Package availability ended on ' || v_package.valid_until::TEXT;
    RETURN;
  END IF;
  
  -- Check room availability using existing function
  SELECT check_room_availability(v_package.room_type_code, p_check_in, p_check_out)
  INTO v_room_available;
  
  RETURN QUERY SELECT 
    v_package.id,
    v_package.code,
    v_package.name,
    v_package.description,
    v_package.package_price,
    v_package.currency,
    v_package.room_type_code,
    v_package.room_type_name,
    v_package.nights,
    v_package.extras,
    v_package.image_url,
    v_package.is_featured,
    v_room_available,
    CASE 
      WHEN v_room_available THEN 'Package available for booking'
      ELSE 'Package sold out for these dates'
    END::TEXT;
END;
$$;


ALTER FUNCTION "public"."get_package_with_availability"("p_package_code" character varying, "p_check_in" "date", "p_check_out" "date") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."get_package_with_availability"("p_package_code" character varying, "p_check_in" "date", "p_check_out" "date") IS 'Gets package details and checks if it is available for the specified dates. Validates nights and date range.';



CREATE OR REPLACE FUNCTION "public"."increment_coupon_usage"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    AS $$
BEGIN
  UPDATE coupons
  SET current_uses = current_uses + 1,
      updated_at = NOW()
  WHERE id = NEW.coupon_id;
  
  RETURN NEW;
END;
$$;


ALTER FUNCTION "public"."increment_coupon_usage"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."is_weekend_date"("p_date" "date") RETURNS boolean
    LANGUAGE "plpgsql" STABLE
    AS $$
DECLARE
  dow INTEGER;
  is_wknd BOOLEAN;
BEGIN
  dow := EXTRACT(DOW FROM p_date);
  
  SELECT is_weekend INTO is_wknd
  FROM weekend_definitions
  WHERE day_of_week = dow;
  
  RETURN COALESCE(is_wknd, false);
END;
$$;


ALTER FUNCTION "public"."is_weekend_date"("p_date" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."update_updated_at_column"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    AS $$
BEGIN
  NEW.updated_at = NOW();
  RETURN NEW;
END;
$$;


ALTER FUNCTION "public"."update_updated_at_column"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."validate_coupon"("p_coupon_code" character varying, "p_booking_date" "date", "p_room_subtotal" numeric, "p_extras_total" numeric, "p_guest_email" character varying DEFAULT NULL::character varying) RETURNS TABLE("is_valid" boolean, "discount_amount" numeric, "error_message" "text", "coupon_id" "uuid")
    LANGUAGE "plpgsql"
    AS $$
DECLARE
  v_coupon RECORD;
  v_applicable_amount DECIMAL;
  v_discount DECIMAL;
  v_guest_usage_count INTEGER;
  v_total_amount DECIMAL;
BEGIN
  -- Get coupon details
  SELECT * INTO v_coupon
  FROM coupons
  WHERE code = p_coupon_code
    AND is_active = true;
  
  -- Check if coupon exists
  IF v_coupon IS NULL THEN
    RETURN QUERY SELECT false, 0::DECIMAL, 'Invalid coupon code'::TEXT, NULL::UUID;
    RETURN;
  END IF;
  
  -- Check validity dates
  IF v_coupon.valid_from IS NOT NULL AND p_booking_date < v_coupon.valid_from THEN
    RETURN QUERY SELECT false, 0::DECIMAL, 'Coupon not yet valid'::TEXT, NULL::UUID;
    RETURN;
  END IF;
  
  IF v_coupon.valid_until IS NOT NULL AND p_booking_date > v_coupon.valid_until THEN
    RETURN QUERY SELECT false, 0::DECIMAL, 'Coupon has expired'::TEXT, NULL::UUID;
    RETURN;
  END IF;
  
  -- Check max uses (global)
  IF v_coupon.max_uses IS NOT NULL AND v_coupon.current_uses >= v_coupon.max_uses THEN
    RETURN QUERY SELECT false, 0::DECIMAL, 'Coupon usage limit reached'::TEXT, NULL::UUID;
    RETURN;
  END IF;
  
  -- Check max uses per guest (NEW)
  IF v_coupon.max_uses_per_guest IS NOT NULL AND p_guest_email IS NOT NULL THEN
    SELECT COUNT(*) INTO v_guest_usage_count
    FROM coupon_usage
    WHERE coupon_id = v_coupon.id
      AND guest_email = p_guest_email;
    
    IF v_guest_usage_count >= v_coupon.max_uses_per_guest THEN
      RETURN QUERY SELECT false, 0::DECIMAL, 'You have reached the maximum uses for this coupon'::TEXT, NULL::UUID;
      RETURN;
    END IF;
  END IF;
  
  -- Calculate applicable amount
  CASE v_coupon.applies_to
    WHEN 'rooms' THEN
      v_applicable_amount := p_room_subtotal;
    WHEN 'extras' THEN
      v_applicable_amount := p_extras_total;
    WHEN 'both' THEN
      v_applicable_amount := p_room_subtotal + p_extras_total;
  END CASE;
  
  v_total_amount := p_room_subtotal + p_extras_total;
  
  -- Check minimum booking amount (NEW)
  IF v_coupon.min_booking_amount IS NOT NULL AND v_total_amount < v_coupon.min_booking_amount THEN
    RETURN QUERY SELECT 
      false, 
      0::DECIMAL, 
      'Minimum booking amount of £' || v_coupon.min_booking_amount || ' required'::TEXT, 
      NULL::UUID;
    RETURN;
  END IF;
  
  -- Calculate discount
  IF v_coupon.discount_type = 'percentage' THEN
    v_discount := ROUND(v_applicable_amount * (v_coupon.discount_value / 100), 2);
  ELSE -- 'fixed'
    v_discount := LEAST(v_coupon.discount_value, v_applicable_amount);
  END IF;
  
  RETURN QUERY SELECT true, v_discount, NULL::TEXT, v_coupon.id;
END;
$$;


ALTER FUNCTION "public"."validate_coupon"("p_coupon_code" character varying, "p_booking_date" "date", "p_room_subtotal" numeric, "p_extras_total" numeric, "p_guest_email" character varying) OWNER TO "postgres";


COMMENT ON FUNCTION "public"."validate_coupon"("p_coupon_code" character varying, "p_booking_date" "date", "p_room_subtotal" numeric, "p_extras_total" numeric, "p_guest_email" character varying) IS 'Validates a coupon code and calculates discount amount. Now includes per-guest usage limits and minimum booking amount validation.';


SET default_tablespace = '';

SET default_table_access_method = "heap";


CREATE TABLE IF NOT EXISTS "public"."blocked_dates" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "room_type_id" "uuid",
    "blocked_date" "date" NOT NULL,
    "reason" character varying(255),
    "created_at" timestamp with time zone DEFAULT "now"()
);


ALTER TABLE "public"."blocked_dates" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."coupon_usage" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "coupon_id" "uuid",
    "reservation_id" "uuid",
    "discount_amount" numeric(10,2) NOT NULL,
    "used_at" timestamp with time zone DEFAULT "now"(),
    "guest_email" character varying(255)
);


ALTER TABLE "public"."coupon_usage" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."coupons" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "code" character varying(50) NOT NULL,
    "description" "text",
    "discount_type" character varying(20) NOT NULL,
    "discount_value" numeric(10,2) NOT NULL,
    "applies_to" character varying(20) NOT NULL,
    "valid_from" "date",
    "valid_until" "date",
    "max_uses" integer,
    "current_uses" integer DEFAULT 0,
    "is_active" boolean DEFAULT true,
    "created_at" timestamp with time zone DEFAULT "now"(),
    "updated_at" timestamp with time zone DEFAULT "now"(),
    "created_by" character varying(255),
    "max_uses_per_guest" integer,
    "min_booking_amount" numeric(10,2),
    CONSTRAINT "coupons_applies_to_check" CHECK ((("applies_to")::"text" = ANY ((ARRAY['rooms'::character varying, 'extras'::character varying, 'both'::character varying])::"text"[]))),
    CONSTRAINT "coupons_discount_type_check" CHECK ((("discount_type")::"text" = ANY ((ARRAY['percentage'::character varying, 'fixed'::character varying])::"text"[]))),
    CONSTRAINT "coupons_discount_value_check" CHECK (("discount_value" > (0)::numeric))
);


ALTER TABLE "public"."coupons" OWNER TO "postgres";


COMMENT ON COLUMN "public"."coupons"."max_uses_per_guest" IS 'Maximum times a single guest can use this coupon';



COMMENT ON COLUMN "public"."coupons"."min_booking_amount" IS 'Minimum booking amount required to use coupon';



CREATE TABLE IF NOT EXISTS "public"."extras" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "code" character varying(50) NOT NULL,
    "name" character varying(255) NOT NULL,
    "description" "text",
    "price" numeric(10,2) NOT NULL,
    "category" character varying(100),
    "is_active" boolean DEFAULT true,
    "created_at" timestamp with time zone DEFAULT "now"(),
    "updated_at" timestamp with time zone DEFAULT "now"(),
    "Currency" "text"
);


ALTER TABLE "public"."extras" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."package_extras" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "package_id" "uuid",
    "extra_id" "uuid",
    "quantity" integer DEFAULT 1 NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"()
);


ALTER TABLE "public"."package_extras" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."packages" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "code" character varying(50) NOT NULL,
    "name" character varying(255) NOT NULL,
    "description" "text",
    "package_price" numeric(10,2) NOT NULL,
    "currency" character varying(3) DEFAULT 'GBP'::character varying,
    "room_type_id" "uuid",
    "nights" integer NOT NULL,
    "valid_from" "date",
    "valid_until" "date",
    "image_url" "text",
    "is_featured" boolean DEFAULT false,
    "sort_order" integer DEFAULT 0,
    "is_active" boolean DEFAULT true,
    "created_at" timestamp with time zone DEFAULT "now"(),
    "updated_at" timestamp with time zone DEFAULT "now"(),
    CONSTRAINT "packages_nights_check" CHECK (("nights" > 0))
);


ALTER TABLE "public"."packages" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."reservation_extras" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "reservation_id" "uuid",
    "extra_id" "uuid",
    "extra_code" character varying(50) NOT NULL,
    "extra_name" character varying(255) NOT NULL,
    "price" numeric(10,2) NOT NULL,
    "quantity" integer NOT NULL,
    "subtotal" numeric(10,2) NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"()
);


ALTER TABLE "public"."reservation_extras" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."reservations" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "confirmation_code" character varying(20) NOT NULL,
    "room_type_id" "uuid",
    "room_type_code" character varying(50) NOT NULL,
    "room_name" character varying(255) NOT NULL,
    "check_in" "date" NOT NULL,
    "check_out" "date" NOT NULL,
    "nights" integer NOT NULL,
    "adults" integer NOT NULL,
    "room_subtotal" numeric(10,2) NOT NULL,
    "extras_total" numeric(10,2) DEFAULT 0,
    "total" numeric(10,2) NOT NULL,
    "currency" character varying(3) DEFAULT 'GBP'::character varying,
    "guest_first_name" character varying(100) NOT NULL,
    "guest_last_name" character varying(100) NOT NULL,
    "guest_email" character varying(255) NOT NULL,
    "guest_phone" character varying(50),
    "status" character varying(50) DEFAULT 'confirmed'::character varying,
    "created_at" timestamp with time zone DEFAULT "now"(),
    "updated_at" timestamp with time zone DEFAULT "now"(),
    "coupon_code" character varying(50),
    "coupon_discount" numeric(10,2) DEFAULT 0,
    "package_id" "uuid",
    "discount_amount" numeric(10,2) DEFAULT 0,
    "notes" "text",
    "payment_status" character varying(20) DEFAULT 'unpaid'::character varying
);


ALTER TABLE "public"."reservations" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."room_types" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "code" character varying(50) NOT NULL,
    "name" character varying(255) NOT NULL,
    "description" "text",
    "max_adults" integer DEFAULT 2,
    "image_url" "text",
    "images" "jsonb" DEFAULT '[]'::"jsonb",
    "amenities" "jsonb" DEFAULT '[]'::"jsonb",
    "is_active" boolean DEFAULT true,
    "created_at" timestamp with time zone DEFAULT "now"(),
    "updated_at" timestamp with time zone DEFAULT "now"(),
    "base_price_per_night" numeric,
    "base_price_per_night_weekday" numeric(10,2) NOT NULL,
    "base_price_per_night_weekend" numeric(10,2) NOT NULL,
    "currency" character varying(3) DEFAULT 'GBP'::character varying
);


ALTER TABLE "public"."room_types" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."seasonal_pricing" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "room_type_id" "uuid",
    "start_date" "date" NOT NULL,
    "end_date" "date" NOT NULL,
    "price_per_night" numeric(10,2) NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"()
);


ALTER TABLE "public"."seasonal_pricing" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."weekend_definitions" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "day_of_week" integer NOT NULL,
    "is_weekend" boolean DEFAULT false NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"(),
    "updated_at" timestamp with time zone DEFAULT "now"(),
    CONSTRAINT "weekend_definitions_day_of_week_check" CHECK ((("day_of_week" >= 0) AND ("day_of_week" <= 6)))
);


ALTER TABLE "public"."weekend_definitions" OWNER TO "postgres";


ALTER TABLE ONLY "public"."blocked_dates"
    ADD CONSTRAINT "blocked_dates_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."blocked_dates"
    ADD CONSTRAINT "blocked_dates_room_type_id_blocked_date_key" UNIQUE ("room_type_id", "blocked_date");



ALTER TABLE ONLY "public"."coupon_usage"
    ADD CONSTRAINT "coupon_usage_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."coupons"
    ADD CONSTRAINT "coupons_code_key" UNIQUE ("code");



ALTER TABLE ONLY "public"."coupons"
    ADD CONSTRAINT "coupons_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."extras"
    ADD CONSTRAINT "extras_code_key" UNIQUE ("code");



ALTER TABLE ONLY "public"."extras"
    ADD CONSTRAINT "extras_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."package_extras"
    ADD CONSTRAINT "package_extras_package_id_extra_id_key" UNIQUE ("package_id", "extra_id");



ALTER TABLE ONLY "public"."package_extras"
    ADD CONSTRAINT "package_extras_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."packages"
    ADD CONSTRAINT "packages_code_key" UNIQUE ("code");



ALTER TABLE ONLY "public"."packages"
    ADD CONSTRAINT "packages_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."reservation_extras"
    ADD CONSTRAINT "reservation_extras_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."reservations"
    ADD CONSTRAINT "reservations_confirmation_code_key" UNIQUE ("confirmation_code");



ALTER TABLE ONLY "public"."reservations"
    ADD CONSTRAINT "reservations_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."room_types"
    ADD CONSTRAINT "room_types_code_key" UNIQUE ("code");



ALTER TABLE ONLY "public"."room_types"
    ADD CONSTRAINT "room_types_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."seasonal_pricing"
    ADD CONSTRAINT "seasonal_pricing_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."weekend_definitions"
    ADD CONSTRAINT "weekend_definitions_day_of_week_key" UNIQUE ("day_of_week");



ALTER TABLE ONLY "public"."weekend_definitions"
    ADD CONSTRAINT "weekend_definitions_pkey" PRIMARY KEY ("id");



CREATE INDEX "idx_blocked_dates_lookup" ON "public"."blocked_dates" USING "btree" ("room_type_id", "blocked_date");



CREATE INDEX "idx_coupon_usage_coupon" ON "public"."coupon_usage" USING "btree" ("coupon_id");



CREATE INDEX "idx_coupon_usage_reservation" ON "public"."coupon_usage" USING "btree" ("reservation_id");



CREATE INDEX "idx_coupons_active" ON "public"."coupons" USING "btree" ("is_active", "valid_from", "valid_until");



CREATE INDEX "idx_coupons_code" ON "public"."coupons" USING "btree" ("code");



CREATE INDEX "idx_package_extras_package" ON "public"."package_extras" USING "btree" ("package_id");



CREATE INDEX "idx_packages_active" ON "public"."packages" USING "btree" ("is_active", "valid_from", "valid_until");



CREATE INDEX "idx_packages_featured" ON "public"."packages" USING "btree" ("is_featured", "is_active");



CREATE INDEX "idx_reservations_confirmation" ON "public"."reservations" USING "btree" ("confirmation_code");



CREATE INDEX "idx_reservations_dates" ON "public"."reservations" USING "btree" ("check_in", "check_out");



CREATE INDEX "idx_seasonal_pricing_dates" ON "public"."seasonal_pricing" USING "btree" ("room_type_id", "start_date", "end_date");



CREATE OR REPLACE TRIGGER "trg_increment_coupon_usage" AFTER INSERT ON "public"."coupon_usage" FOR EACH ROW EXECUTE FUNCTION "public"."increment_coupon_usage"();



CREATE OR REPLACE TRIGGER "update_coupons_updated_at" BEFORE UPDATE ON "public"."coupons" FOR EACH ROW EXECUTE FUNCTION "public"."update_updated_at_column"();



CREATE OR REPLACE TRIGGER "update_extras_updated_at" BEFORE UPDATE ON "public"."extras" FOR EACH ROW EXECUTE FUNCTION "public"."update_updated_at_column"();



CREATE OR REPLACE TRIGGER "update_packages_updated_at" BEFORE UPDATE ON "public"."packages" FOR EACH ROW EXECUTE FUNCTION "public"."update_updated_at_column"();



CREATE OR REPLACE TRIGGER "update_reservations_updated_at" BEFORE UPDATE ON "public"."reservations" FOR EACH ROW EXECUTE FUNCTION "public"."update_updated_at_column"();



CREATE OR REPLACE TRIGGER "update_room_types_updated_at" BEFORE UPDATE ON "public"."room_types" FOR EACH ROW EXECUTE FUNCTION "public"."update_updated_at_column"();



ALTER TABLE ONLY "public"."blocked_dates"
    ADD CONSTRAINT "blocked_dates_room_type_id_fkey" FOREIGN KEY ("room_type_id") REFERENCES "public"."room_types"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."coupon_usage"
    ADD CONSTRAINT "coupon_usage_coupon_id_fkey" FOREIGN KEY ("coupon_id") REFERENCES "public"."coupons"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."coupon_usage"
    ADD CONSTRAINT "coupon_usage_reservation_id_fkey" FOREIGN KEY ("reservation_id") REFERENCES "public"."reservations"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."package_extras"
    ADD CONSTRAINT "package_extras_extra_id_fkey" FOREIGN KEY ("extra_id") REFERENCES "public"."extras"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."package_extras"
    ADD CONSTRAINT "package_extras_package_id_fkey" FOREIGN KEY ("package_id") REFERENCES "public"."packages"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."packages"
    ADD CONSTRAINT "packages_room_type_id_fkey" FOREIGN KEY ("room_type_id") REFERENCES "public"."room_types"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."reservation_extras"
    ADD CONSTRAINT "reservation_extras_extra_id_fkey" FOREIGN KEY ("extra_id") REFERENCES "public"."extras"("id");



ALTER TABLE ONLY "public"."reservation_extras"
    ADD CONSTRAINT "reservation_extras_reservation_id_fkey" FOREIGN KEY ("reservation_id") REFERENCES "public"."reservations"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."reservations"
    ADD CONSTRAINT "reservations_package_id_fkey" FOREIGN KEY ("package_id") REFERENCES "public"."packages"("id");



ALTER TABLE ONLY "public"."reservations"
    ADD CONSTRAINT "reservations_room_type_id_fkey" FOREIGN KEY ("room_type_id") REFERENCES "public"."room_types"("id");



ALTER TABLE ONLY "public"."seasonal_pricing"
    ADD CONSTRAINT "seasonal_pricing_room_type_id_fkey" FOREIGN KEY ("room_type_id") REFERENCES "public"."room_types"("id") ON DELETE CASCADE;



CREATE POLICY "Allow public insert of reservations" ON "public"."reservations" FOR INSERT TO "anon" WITH CHECK (true);



CREATE POLICY "Allow public read of active coupons" ON "public"."coupons" FOR SELECT TO "anon" USING (("is_active" = true));



CREATE POLICY "Allow public read of active extras" ON "public"."extras" FOR SELECT TO "anon" USING (("is_active" = true));



CREATE POLICY "Allow public read of active room types" ON "public"."room_types" FOR SELECT TO "anon" USING (("is_active" = true));



CREATE POLICY "Allow public update of coupon usage" ON "public"."coupons" FOR UPDATE TO "anon" USING (("is_active" = true));



CREATE POLICY "Anyone can insert coupon usage" ON "public"."coupon_usage" FOR INSERT WITH CHECK (true);



CREATE POLICY "Public can read active coupons" ON "public"."coupons" FOR SELECT TO "anon" USING (("is_active" = true));



CREATE POLICY "Public can view active extras" ON "public"."extras" FOR SELECT USING (("is_active" = true));



CREATE POLICY "Public can view active packages" ON "public"."packages" FOR SELECT USING (("is_active" = true));



CREATE POLICY "Public can view active room types" ON "public"."room_types" FOR SELECT USING (("is_active" = true));



CREATE POLICY "Public can view blocked dates" ON "public"."blocked_dates" FOR SELECT USING (true);



CREATE POLICY "Public can view coupons" ON "public"."coupons" FOR SELECT USING (("is_active" = true));



CREATE POLICY "Public can view package extras" ON "public"."package_extras" FOR SELECT USING (true);



CREATE POLICY "Public can view seasonal pricing" ON "public"."seasonal_pricing" FOR SELECT USING (true);



CREATE POLICY "Public can view weekend definitions" ON "public"."weekend_definitions" FOR SELECT USING (true);



CREATE POLICY "anon_insert_reservation_extras" ON "public"."reservation_extras" FOR INSERT TO "authenticated", "anon" WITH CHECK (true);



CREATE POLICY "anon_insert_reservations" ON "public"."reservations" FOR INSERT TO "authenticated", "anon" WITH CHECK (true);



ALTER TABLE "public"."coupons" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."seasonal_pricing" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."weekend_definitions" ENABLE ROW LEVEL SECURITY;


GRANT USAGE ON SCHEMA "public" TO "postgres";
GRANT USAGE ON SCHEMA "public" TO "anon";
GRANT USAGE ON SCHEMA "public" TO "authenticated";
GRANT USAGE ON SCHEMA "public" TO "service_role";



GRANT ALL ON FUNCTION "public"."calculate_room_price"("p_room_type_code" character varying, "p_check_in" "date", "p_check_out" "date") TO "anon";
GRANT ALL ON FUNCTION "public"."calculate_room_price"("p_room_type_code" character varying, "p_check_in" "date", "p_check_out" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."calculate_room_price"("p_room_type_code" character varying, "p_check_in" "date", "p_check_out" "date") TO "service_role";



GRANT ALL ON FUNCTION "public"."check_multi_room_availability"("p_room_type_code" character varying, "p_check_in" "date", "p_check_out" "date", "p_num_adults" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."check_multi_room_availability"("p_room_type_code" character varying, "p_check_in" "date", "p_check_out" "date", "p_num_adults" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."check_multi_room_availability"("p_room_type_code" character varying, "p_check_in" "date", "p_check_out" "date", "p_num_adults" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."check_room_availability"("p_room_type_code" character varying, "p_check_in" "date", "p_check_out" "date") TO "anon";
GRANT ALL ON FUNCTION "public"."check_room_availability"("p_room_type_code" character varying, "p_check_in" "date", "p_check_out" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."check_room_availability"("p_room_type_code" character varying, "p_check_in" "date", "p_check_out" "date") TO "service_role";



GRANT ALL ON FUNCTION "public"."generate_confirmation_code"() TO "anon";
GRANT ALL ON FUNCTION "public"."generate_confirmation_code"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."generate_confirmation_code"() TO "service_role";



GRANT ALL ON FUNCTION "public"."get_available_packages"("p_check_in" "date", "p_check_out" "date") TO "anon";
GRANT ALL ON FUNCTION "public"."get_available_packages"("p_check_in" "date", "p_check_out" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."get_available_packages"("p_check_in" "date", "p_check_out" "date") TO "service_role";



GRANT ALL ON FUNCTION "public"."get_available_rooms"("p_check_in" "date", "p_check_out" "date", "p_adults" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."get_available_rooms"("p_check_in" "date", "p_check_out" "date", "p_adults" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."get_available_rooms"("p_check_in" "date", "p_check_out" "date", "p_adults" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."get_package_with_availability"("p_package_code" character varying, "p_check_in" "date", "p_check_out" "date") TO "anon";
GRANT ALL ON FUNCTION "public"."get_package_with_availability"("p_package_code" character varying, "p_check_in" "date", "p_check_out" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."get_package_with_availability"("p_package_code" character varying, "p_check_in" "date", "p_check_out" "date") TO "service_role";



GRANT ALL ON FUNCTION "public"."increment_coupon_usage"() TO "anon";
GRANT ALL ON FUNCTION "public"."increment_coupon_usage"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."increment_coupon_usage"() TO "service_role";



GRANT ALL ON FUNCTION "public"."is_weekend_date"("p_date" "date") TO "anon";
GRANT ALL ON FUNCTION "public"."is_weekend_date"("p_date" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."is_weekend_date"("p_date" "date") TO "service_role";



GRANT ALL ON FUNCTION "public"."update_updated_at_column"() TO "anon";
GRANT ALL ON FUNCTION "public"."update_updated_at_column"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."update_updated_at_column"() TO "service_role";



GRANT ALL ON FUNCTION "public"."validate_coupon"("p_coupon_code" character varying, "p_booking_date" "date", "p_room_subtotal" numeric, "p_extras_total" numeric, "p_guest_email" character varying) TO "anon";
GRANT ALL ON FUNCTION "public"."validate_coupon"("p_coupon_code" character varying, "p_booking_date" "date", "p_room_subtotal" numeric, "p_extras_total" numeric, "p_guest_email" character varying) TO "authenticated";
GRANT ALL ON FUNCTION "public"."validate_coupon"("p_coupon_code" character varying, "p_booking_date" "date", "p_room_subtotal" numeric, "p_extras_total" numeric, "p_guest_email" character varying) TO "service_role";



GRANT ALL ON TABLE "public"."blocked_dates" TO "anon";
GRANT ALL ON TABLE "public"."blocked_dates" TO "authenticated";
GRANT ALL ON TABLE "public"."blocked_dates" TO "service_role";



GRANT ALL ON TABLE "public"."coupon_usage" TO "anon";
GRANT ALL ON TABLE "public"."coupon_usage" TO "authenticated";
GRANT ALL ON TABLE "public"."coupon_usage" TO "service_role";



GRANT ALL ON TABLE "public"."coupons" TO "anon";
GRANT ALL ON TABLE "public"."coupons" TO "authenticated";
GRANT ALL ON TABLE "public"."coupons" TO "service_role";



GRANT ALL ON TABLE "public"."extras" TO "anon";
GRANT ALL ON TABLE "public"."extras" TO "authenticated";
GRANT ALL ON TABLE "public"."extras" TO "service_role";



GRANT ALL ON TABLE "public"."package_extras" TO "anon";
GRANT ALL ON TABLE "public"."package_extras" TO "authenticated";
GRANT ALL ON TABLE "public"."package_extras" TO "service_role";



GRANT ALL ON TABLE "public"."packages" TO "anon";
GRANT ALL ON TABLE "public"."packages" TO "authenticated";
GRANT ALL ON TABLE "public"."packages" TO "service_role";



GRANT ALL ON TABLE "public"."reservation_extras" TO "anon";
GRANT ALL ON TABLE "public"."reservation_extras" TO "authenticated";
GRANT ALL ON TABLE "public"."reservation_extras" TO "service_role";



GRANT ALL ON TABLE "public"."reservations" TO "anon";
GRANT ALL ON TABLE "public"."reservations" TO "authenticated";
GRANT ALL ON TABLE "public"."reservations" TO "service_role";



GRANT ALL ON TABLE "public"."room_types" TO "anon";
GRANT ALL ON TABLE "public"."room_types" TO "authenticated";
GRANT ALL ON TABLE "public"."room_types" TO "service_role";



GRANT ALL ON TABLE "public"."seasonal_pricing" TO "anon";
GRANT ALL ON TABLE "public"."seasonal_pricing" TO "authenticated";
GRANT ALL ON TABLE "public"."seasonal_pricing" TO "service_role";



GRANT ALL ON TABLE "public"."weekend_definitions" TO "anon";
GRANT ALL ON TABLE "public"."weekend_definitions" TO "authenticated";
GRANT ALL ON TABLE "public"."weekend_definitions" TO "service_role";



ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "service_role";







