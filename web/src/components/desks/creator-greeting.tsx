"use client";

import { useEffect, useState } from "react";

function greetingFor(hour: number): string {
  if (hour < 12) return "Good morning";
  if (hour < 17) return "Good afternoon";
  return "Good evening";
}

export function CreatorDeskGreeting({ name }: { name: string }) {
  const [greeting, setGreeting] = useState("Welcome");
  const [date, setDate] = useState("");
  useEffect(() => {
    setGreeting(greetingFor(new Date().getHours()));
    setDate(new Intl.DateTimeFormat(undefined, {
      weekday: "long", month: "long", day: "numeric",
    }).format(new Date()));
  }, []);
  return <><p className="role-desk__date">{date || " "}</p><h1>{greeting}, {name}.</h1></>;
}
